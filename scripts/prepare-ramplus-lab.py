#!/usr/bin/env python3
"""Experimental Core ML conversion of the official RAM++ model for local photo comparison."""
import argparse
import json
import shutil
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--source", type=Path, required=True, help="Local official recognize-anything checkout")
    parser.add_argument("--output", type=Path, required=True, help="New output directory")
    args = parser.parse_args()
    import sys
    import numpy as np
    import torch
    import coremltools as ct
    sys.path.insert(0, str(args.source.resolve()))
    from ram.models import ram_plus

    labels = args.source / "ram/data/ram_tag_list.txt"
    thresholds = args.source / "ram/data/ram_tag_list_threshold.txt"
    names = labels.read_text().splitlines()
    limits = [float(x) for x in thresholds.read_text().splitlines()]
    if len(names) != 4585 or len(limits) != 4585 or not all(0 <= x <= 1 for x in limits):
        raise ValueError("Invalid official label and threshold files")
    if args.output.exists():
        raise FileExistsError("Choose a new output directory")
    model = ram_plus(pretrained=str(args.checkpoint.resolve()), image_size=384, vit="swin_l").cpu().eval()

    class TagLogits(torch.nn.Module):
        def __init__(self, base):
            super().__init__()
            self.base = base
            self.register_buffer("mean", torch.tensor([.485, .456, .406]).view(1, 3, 1, 1))
            self.register_buffer("std", torch.tensor([.229, .224, .225]).view(1, 3, 1, 1))

        def forward(self, image):
            m = self.base
            embeddings = m.image_proj(m.visual_encoder((image - self.mean) / self.std))
            mask = torch.ones_like(embeddings[:, :, 0], dtype=torch.long)
            global_image = torch.nn.functional.normalize(embeddings[:, 0, :], dim=-1)
            bank = m.label_embed.reshape(4585, -1, 512)
            relevance = (m.reweight_scale.exp() * global_image @ m.label_embed.t()).reshape(1, 4585, -1)
            weights = torch.softmax(relevance, dim=-1)
            weighted = torch.matmul(weights.transpose(0, 1), bank).transpose(0, 1).squeeze(2)
            query = torch.relu(m.wordvec_proj(weighted))
            result = m.tagging_head(encoder_embeds=query, encoder_hidden_states=embeddings,
                                    encoder_attention_mask=mask, return_dict=False, mode="tagging")[0]
            return m.fc(result).squeeze(-1)

    wrapper = TagLogits(model).eval()
    torch.manual_seed(53)
    sample = torch.rand(1, 3, 384, 384)
    with torch.no_grad():
        reference = wrapper(sample)
        traced = torch.jit.trace(wrapper, sample, strict=False, check_trace=False)
        torch.testing.assert_close(traced(sample), reference)
    if list(reference.shape) != [1, 4585] or not torch.isfinite(reference).all():
        raise ValueError("Unexpected logits")
    converted = ct.convert(
        traced, convert_to="mlprogram",
        inputs=[ct.ImageType(name="image", shape=sample.shape, scale=1 / 255,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="logits")],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT32,
    )
    # Validate Core ML against the same quantized RGB image on macOS, not just trace parity.
    from PIL import Image
    pixels = (sample[0].permute(1, 2, 0).numpy() * 255).round().astype(np.uint8)
    photo = Image.fromarray(pixels, "RGB")
    input_tensor = torch.from_numpy(pixels.copy()).permute(2, 0, 1).unsqueeze(0).float() / 255
    with torch.no_grad():
        reference = wrapper(input_tensor).numpy()
    actual = np.asarray(converted.predict({"image": photo})["logits"])
    if actual.shape != reference.shape or not np.isfinite(actual).all():
        raise ValueError("Unexpected Core ML output")
    max_error = float(np.max(np.abs(actual - reference)))
    if not np.allclose(actual, reference, rtol=0.005, atol=0.03):
        raise ValueError(f"Core ML parity failed; max absolute logit difference {max_error:.6f}")
    args.output.mkdir(parents=True)
    converted.save(str(args.output / "RAMPlus.mlpackage"))
    shutil.copyfile(labels, args.output / labels.name)
    shutil.copyfile(thresholds, args.output / thresholds.name)
    (args.output / "conversion-report.json").write_text(json.dumps({
        "architecture": "RAM++ Swin-Large", "precision": "float32", "max_logit_error": max_error,
        "source": "https://github.com/xinyu1205/recognize-anything",
        "checkpoint": args.checkpoint.name, "labels": 4585,
        "note": "Synthetic input parity only, not a recognition benchmark."
    }, indent=2))
    print("Saved", args.output)


if __name__ == "__main__":
    main()
