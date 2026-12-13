# RAM++ experimental photo lab (Build 53)

This experiment is isolated from live provider ranking and profile updates. Use ordinary local photos to compare recognition quality. Nothing is uploaded. Apple Vision and existing models remain unchanged. No model weights ship with the IPA; conversion and device viability are not yet established.

## Quick desktop test

Install numpy, Pillow and onnxruntime in a Python environment. Obtain the INT8 ONNX model and its matching label/threshold files from https://huggingface.co/anakhiu/ram-plus-onnx-int8 (revision f5226bd4d7667a08fe475b95dcf0be66c86aa4fb). Model reference SHA-256: 44836da6724dcbdd7446632599c190426af96bd47d4457d47d876b019e10f8bd. Verify the files and keep them local.

    python scripts/benchmark-ramplus.py --self-test
    python scripts/benchmark-ramplus.py --model-dir ~/RAMPlus --images photo1.jpg photo2.jpg --output report.json

Uses 384x384 RGB resize, ImageNet normalization, a single sigmoid, and the original per-tag thresholds. Report includes inference time, load time and detected labels; no input photo paths are written. INT8 is a third-party export, not the reference model.

## iPhone lab

On a Mac with ample memory, clone https://github.com/xinyu1205/recognize-anything, install its dependencies in an isolated Python environment along with compatible PyTorch, coremltools, numpy and Pillow. Use the official trusted RAM++ checkpoint at https://huggingface.co/xinyu1205/recognize-anything-plus-model/tree/84d4aee3a0265c4e0df1f714f0572011d1bf2ec3 (ram_plus_swin_large_14m.pth).

    python scripts/prepare-ramplus-lab.py --source /path/to/recognize-anything --checkpoint /path/to/ram_plus_swin_large_14m.pth --output ./RAMPlusLab

The experimental exporter requests FP32 rather than quantization to preserve baseline quality. It attempts numerical parity with PyTorch on synthetic RGB input before saving. Core ML operator support, memory pressure and physical-device behavior are not verified; conversion may fail. Do not treat the conversion script as a validated model download.

Copy the resulting RAMPlusLab folder to Files on the iPhone. Open Settings > Visual intelligence & on-device models > RAM++ photo lab. Select the folder and an ordinary local photo, then Run comparison. The panel reports RAM++ inference/load duration, accepted tags, and Apple Vision duration/top labels. Scores and vocabularies differ, so compare against independently annotated ground truth instead of directly comparing confidence values.

Use a consistent set of everyday photos (indoor/outdoor, objects, lighting, composition, common activities). Record precision, recall and false positives against human labels, plus cold/warm timing and peak process memory using Instruments. Stop if memory pressure, device heat or app termination occurs. Device compatibility has not been validated. Avoid large inputs and run only one analysis at a time. No automatic analysis, provider requests, ranking changes, or model download during browsing.

## Attribution

RAM++: Huang et al., Open-Set Image Tagging with Multi-Grained Text Supervision (https://arxiv.org/abs/2310.15200). Official implementation and weights: Apache-2.0. Third-party ONNX quantization: anakhiu, derived from CannotFindObject/RAM_ONNX. Refer to upstream licenses before distributing weights.
