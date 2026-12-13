#!/usr/bin/env python3
"""Local general-photography RAM++ ONNX benchmark; no uploads."""
import argparse
import json
import math
import time
from pathlib import Path


def select_tags(logits, labels, thresholds):
    if len(logits) != len(labels) or len(labels) != len(thresholds):
        raise ValueError("Mismatched output and vocabulary")
    result = []
    for value, label, threshold in zip(logits, labels, thresholds):
        if not math.isfinite(value) or not math.isfinite(threshold) or not 0 <= threshold <= 1:
            raise ValueError("Invalid logit or threshold")
        score = 1 / (1 + math.exp(-max(-80, min(80, float(value)))))
        if score > threshold:
            result.append({"tag": label, "score": score})
    return sorted(result, key=lambda x: -x["score"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-dir", type=Path)
    parser.add_argument("--model-file", default="ram_plus_int8.onnx")
    parser.add_argument("--images", type=Path, nargs="+")
    parser.add_argument("--output", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        tags = select_tags([10., 10., -10., 0.], ["positive", "disabled", "negative", "equal"], [.65, 1., .65, .5])
        assert [x["tag"] for x in tags] == ["positive"]
        try:
            select_tags([float("nan")], ["bad"], [.5])
        except ValueError:
            pass
        else:
            raise AssertionError("Non-finite score accepted")
        print("RAM++ score tests passed")
        return
    if not args.model_dir or not args.images or not args.output:
        parser.error("--model-dir, --images and --output are required")
    import numpy as np
    import onnxruntime as ort
    from PIL import Image, ImageOps

    labels = (args.model_dir / "ram_tag_list.txt").read_text().splitlines()
    thresholds = list(map(float, (args.model_dir / "ram_tag_list_threshold.txt").read_text().splitlines()))
    if len(labels) != 4585 or len(thresholds) != 4585:
        raise ValueError("Expected 4,585 ordered labels and thresholds")
    start = time.perf_counter()
    session = ort.InferenceSession(str(args.model_dir / args.model_file), providers=["CPUExecutionProvider"])
    load_ms = (time.perf_counter() - start) * 1000
    inputs, outputs = session.get_inputs(), session.get_outputs()
    if len(inputs) != 1 or len(outputs) != 1 or inputs[0].shape != [1, 3, 384, 384]:
        raise ValueError("Unexpected ONNX model interface")
    mean = np.array([.485, .456, .406], dtype=np.float32)
    std = np.array([.229, .224, .225], dtype=np.float32)
    rows = []
    for index, path in enumerate(args.images):
        with Image.open(path) as image:
            photo = ImageOps.exif_transpose(image).convert("RGB").resize((384, 384), Image.Resampling.BILINEAR)
            tensor = ((np.asarray(photo, dtype=np.float32) / 255. - mean) / std).transpose(2, 0, 1)[None]
        start = time.perf_counter()
        output = session.run([outputs[0].name], {inputs[0].name: tensor})[0]
        elapsed = (time.perf_counter() - start) * 1000
        if output.shape != (1, 4585):
            raise ValueError("Unexpected logits shape")
        rows.append({"sample": index + 1, "inference_ms": elapsed,
                     "tags": select_tags(output[0], labels, thresholds)})
    args.output.write_text(json.dumps({"model": args.model_file, "load_ms": load_ms, "samples": rows}, indent=2))
    print("Saved local report:", args.output)


if __name__ == "__main__":
    main()
