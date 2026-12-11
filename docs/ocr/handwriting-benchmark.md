# SMART-OCR R4B handwriting photo benchmark

Use de-identified or synthetic samples. This evaluation does not write case records.
The app compares ML Kit Devanagari and Latin on the same picked image and can
score a third transcription from an offline model against the same reference.
Recognition errors and successful empty transcriptions are reported separately.

## Offline candidate run

These publisher-provided PP-OCRv5 ONNX models recognize cropped text lines.
They are evaluation candidates for handwriting. The upstream language support,
download size and Apache-2.0 model-card license do not establish handwriting
accuracy, Android compatibility or suitability for distribution in the APK.

| Language | Model files at pinned revision | ONNX file |
| --- | --- | --- |
| Hindi | [Devanagari, revision 251aec1](https://huggingface.co/PaddlePaddle/devanagari_PP-OCRv5_mobile_rec_onnx/tree/251aec1) | 7.91 MB |
| English | [English, revision 3fafbc3](https://huggingface.co/PaddlePaddle/en_PP-OCRv5_mobile_rec_onnx/tree/3fafbc3) | 7.85 MB |

Put each revision's `inference.onnx` and `inference.yml` in its own local
directory. The runner verifies both files against pinned SHA-256 hashes before
loading them. It uses CPU inference without network calls. Install the desktop
dependencies in a virtual environment before turning off the network.

```sh
python -m pip install numpy onnxruntime opencv-python-headless PyYAML
python tools/benchmark_handwriting.py hi /path/to/hindi-model hi-01.png hi-02.png
python tools/benchmark_handwriting.py en /path/to/english-model en-01.png
```

The runner uses the [PaddleX recognizer's](https://github.com/PaddlePaddle/PaddleX/blob/release/3.7/paddlex/inference/models/text_recognition/processors.py)
BGR line resize, normalization and CTC decoding. It emits local stdout with the
transcription and inference time for each input in order. Its timing excludes
session initialization, preprocessing and decoding.

As an English handwriting-specific alternative, [Microsoft TrOCR
Small](https://huggingface.co/microsoft/trocr-small-handwritten) is trained on IAM
line images and lists an MIT license. Its published [PyTorch
weights](https://huggingface.co/microsoft/trocr-small-handwritten/blob/main/pytorch_model.bin)
are 246 MB. Any converted version needs its own verified revision, file hashes,
runtime, license and measured size before a mobile trial.

## Device evaluation

1. Prepare tight single-line crops and verified references by language, writer
   and photo quality. Use the same crops throughout. Add a separate full-page
   cohort after implementing line detection and ordering for the candidate.
   Include blank and unreadable crops and count false transcriptions separately.
2. In the Android case form, open **OCR दस्तावेज़** and select
   **हस्तलेखन OCR — प्रयोगात्मक परीक्षण**. Choose the sample language and crop,
   enter the correct text, and record CER, WER and latency
   for both ML Kit engines. Add the third transcription for the same crop when
   available. Preserve empty predictions as errors and record engine failures.
3. Track writer and sample counts and per-language character and word errors
   divided by the summed reference counts. Record cold and warm P50/P95
   latency, peak PSS, device model, Android version, ABI, runtime version and
   model size. Report desktop latency separately from Android latency.
4. Repeat on a reference Android device in airplane mode. Agree on minimum
   sample counts and per-language acceptance thresholds before approving a
   model for case-form use. Confirm redistribution terms for the exact weights
   and runtime and review the measured APK and optional model size.

Initial smoke run used one rendered printed line per language on Linux x64.
Both outputs matched their references and the Hindi weights were rejected
when supplied to the English runner. A blank white crop produced an empty
result in the Hindi model and `EMPY` in the English model. Preserve such raw
outputs in evaluation so they count as false transcriptions. Handwriting and
Android candidate measurements are pending.
