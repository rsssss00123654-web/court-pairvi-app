"""Run one of the pinned PP-OCRv5 line recognizers locally on a CPU."""

import argparse
import hashlib
from itertools import groupby
import json
from math import ceil
from pathlib import Path
from time import perf_counter_ns

import cv2
import numpy as np
import onnxruntime as ort
import yaml


MODEL_HASHES = {
    "hi": (
        "cb789212ce96c69d3e74728ae4309d179281d68cb3945d0616b67cafab41c986",
        "9bd172dd26440c8ce94d1cde5d5baea6aefdc7cf3c5c8492e0beedef656d4e54",
    ),
    "en": (
        "b5f833dfc5d0eb71da397b4efa06ebeee9b431b690a47d6af40d77d8eabc557f",
        "27e91d0582f40168aa218303c76e184bc78fa7a5d105aad0cfbad8458b441067",
    ),
}


def read_verified(path, expected_hash, max_bytes):
    with path.open("rb") as stream:
        data = stream.read(max_bytes + 1)
    if len(data) > max_bytes or hashlib.sha256(data).hexdigest() != expected_hash:
        raise ValueError(f"Unexpected {path.name} size or SHA-256")
    return data


def prepare_line(image):
    height, width = image.shape[:2]
    scaled_width = min(3200, ceil(width * 48 / height))
    resized = cv2.resize(image, (scaled_width, 48))
    tensor = np.zeros((1, 3, 48, max(320, scaled_width)), dtype=np.float32)
    tensor[0, :, :, :scaled_width] = resized.transpose((2, 0, 1)) / 127.5 - 1
    return tensor


def recognize(session, image, characters):
    tensor = prepare_line(image)
    start = perf_counter_ns()
    (scores,) = session.run(None, {session.get_inputs()[0].name: tensor})
    elapsed_ms = (perf_counter_ns() - start) / 1_000_000
    if scores.ndim != 3 or scores.shape[0] != 1:
        raise ValueError("Unexpected recognizer output")
    if scores.shape[-1] != len(characters):
        raise ValueError("Output does not match the pinned character dictionary")
    # Collapse adjacent repeats before dropping the CTC blank (index zero).
    indices = scores[0].argmax(axis=-1)
    text = "".join(characters[index] for index, _ in groupby(indices) if index)
    return {"text": text, "inference_ms": round(elapsed_ms, 2)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("language", choices=MODEL_HASHES)
    parser.add_argument("model_directory", type=Path)
    parser.add_argument("line_images", type=Path, nargs="+")
    args = parser.parse_args()
    weights_hash, config_hash = MODEL_HASHES[args.language]
    try:
        weights = read_verified(
            args.model_directory / "inference.onnx", weights_hash, 10 * 1024**2
        )
        config = read_verified(
            args.model_directory / "inference.yml", config_hash, 16 * 1024
        )
        dictionary = yaml.safe_load(config)["PostProcess"]["character_dict"]
        characters = ["", *dictionary, " "]
    except (OSError, ValueError) as error:
        parser.error(str(error))

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    options.log_severity_level = 3
    session = ort.InferenceSession(
        weights, sess_options=options, providers=["CPUExecutionProvider"]
    )
    failed = False
    for index, path in enumerate(args.line_images, start=1):
        image = cv2.imread(str(path), cv2.IMREAD_COLOR) if path.is_file() else None
        if image is None:
            print(json.dumps({"sample": index, "error": "Image could not be read"}))
            failed = True
            continue
        result = recognize(session, image, characters)
        print(json.dumps({"sample": index, **result}, ensure_ascii=False))
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
