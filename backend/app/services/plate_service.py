"""
SmartPark v2 — License plate recognition service.

Pipeline:
  1. Decode base64 image → numpy array
  2. Grayscale + bilateral filter (remove noise, preserve edges)
  3. Canny edge detection
  4. Find contours, filter for rectangular 4-point shapes (plate candidates)
  5. Perspective transform to straighten the plate region
  6. Threshold to binary (black text on white) via Otsu's method
  7. pytesseract OCR with plate-optimised psm/oem config
  8. Post-process: uppercase, strip non-alphanumeric except hyphens

SRP: this module does OCR and nothing else. It has no Flask imports.
"""

from __future__ import annotations

import base64
import logging
import re
from dataclasses import dataclass

import cv2
import numpy as np
import pytesseract

logger = logging.getLogger(__name__)

# Tesseract config:
#   --psm 8  → treat image as a single word (works well for plates)
#   --oem 3  → use LSTM + legacy engine
#   whitelist: only characters that appear on real plates
TESSERACT_CONFIG = (
    "--psm 8 --oem 3 "
    "-c tessedit_char_whitelist=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-"
)


@dataclass
class PlateResult:
    plate_number: str | None
    confidence: float    # 0.0 → 1.0
    method: str          # "ocr" | "simulation"


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

def recognize_plate(image_b64: str) -> PlateResult:
    """
    Recognise a license plate from a base64-encoded image.

    Args:
        image_b64: Raw base64 string or data-URI (data:image/jpeg;base64,…).

    Returns:
        PlateResult — plate_number is None if recognition failed.
    """
    try:
        image = _decode_image(image_b64)
        preprocessed = _preprocess(image)
        plate_region = _extract_plate_region(preprocessed, image)

        if plate_region is None:
            logger.info("No plate region detected in image")
            return PlateResult(plate_number=None, confidence=0.0, method="ocr")

        raw_text = pytesseract.image_to_string(plate_region, config=TESSERACT_CONFIG)
        plate = _clean_plate_text(raw_text)
        confidence = _estimate_confidence(plate)

        logger.info("OCR result: %r  confidence: %.2f", plate, confidence)
        return PlateResult(plate_number=plate or None, confidence=confidence, method="ocr")

    except Exception:
        # Log full traceback server-side; return a safe neutral result to caller
        logger.exception("Plate recognition pipeline failed")
        return PlateResult(plate_number=None, confidence=0.0, method="ocr")


def simulate_plate(plate_number: str) -> PlateResult:
    """
    Bypass-mode: accept a manually typed plate (gate UI demo / testing).
    No image processing — returns immediately with perfect confidence.
    """
    return PlateResult(
        plate_number=plate_number.upper().strip(),
        confidence=1.0,
        method="simulation",
    )


# ---------------------------------------------------------------------------
# Private helpers
# ---------------------------------------------------------------------------

def _decode_image(image_b64: str) -> np.ndarray:
    """Decode a base64 string (with or without data-URI prefix) to BGR numpy array."""
    # Strip "data:image/jpeg;base64," prefix if present
    raw = image_b64.split(",")[-1]
    data = base64.b64decode(raw)
    arr = np.frombuffer(data, dtype=np.uint8)
    img = cv2.imdecode(arr, cv2.IMREAD_COLOR)
    if img is None:
        raise ValueError("cv2.imdecode returned None — image data may be corrupt")
    return img


def _preprocess(img: np.ndarray) -> np.ndarray:
    """
    Convert to grayscale, denoise, then run Canny edge detection.

    bilateralFilter: smooths flat regions while sharpening edges — ideal for
    retaining the hard edges of plate characters.
    """
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    filtered = cv2.bilateralFilter(gray, d=11, sigmaColor=17, sigmaSpace=17)
    edges = cv2.Canny(filtered, threshold1=30, threshold2=200)
    return edges


def _extract_plate_region(edges: np.ndarray, original: np.ndarray) -> np.ndarray | None:
    """
    Find the most likely license plate rectangle in the edge image.

    Strategy:
      1. Sort contours by area (largest first — plates are big relative to noise)
      2. Approximate each contour as a polygon
      3. Accept 4-point polygons whose bounding box has a plate-like aspect ratio
      4. Crop, upscale 2×, and binarise with Otsu thresholding for OCR
    """
    contours, _ = cv2.findContours(edges, cv2.RETR_TREE, cv2.CHAIN_APPROX_SIMPLE)
    # Only inspect the 15 largest contours — avoids O(n) on noisy images
    contours = sorted(contours, key=cv2.contourArea, reverse=True)[:15]

    for contour in contours:
        perimeter = cv2.arcLength(contour, True)
        approx = cv2.approxPolyDP(contour, 0.018 * perimeter, True)

        if len(approx) == 4:
            x, y, w, h = cv2.boundingRect(approx)
            if h == 0:
                continue
            aspect_ratio = w / h
            # License plates are typically 2:1 to 5:1 (width:height)
            if 1.5 <= aspect_ratio <= 6.0:
                region = original[y : y + h, x : x + w]
                # 2× upscale improves Tesseract accuracy on small regions
                region = cv2.resize(
                    region, None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC
                )
                gray_region = cv2.cvtColor(region, cv2.COLOR_BGR2GRAY)
                # Otsu automatically picks the optimal binarisation threshold
                _, binary = cv2.threshold(
                    gray_region, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU
                )
                return binary

    return None


def _clean_plate_text(text: str) -> str:
    """
    Strip everything that cannot appear on a real plate.
    Returns empty string if the result is too short to be valid.
    """
    cleaned = re.sub(r"[^A-Z0-9\-]", "", text.upper().strip())
    # Minimum 4 characters (e.g. "1234") to reject single-character noise
    return cleaned if len(cleaned) >= 4 else ""


def _estimate_confidence(plate: str) -> float:
    """
    Heuristic confidence score based on plate format plausibility.

    Well-formed plates (2-3 letters + 3-4 digits) score 0.9.
    Any plate of adequate length scores 0.6.
    Empty / too-short result scores 0.0.
    """
    if not plate:
        return 0.0
    # Common format: 2-3 uppercase letters followed by 3-4 digits (e.g. AB1234)
    if re.match(r"^[A-Z]{1,3}[\-]?\d{3,4}$", plate):
        return 0.9
    if len(plate) >= 4:
        return 0.6
    return 0.3
