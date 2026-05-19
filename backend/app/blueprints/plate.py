"""
SmartPark v2 — Plate recognition blueprint.

Routes:
    POST /api/plate/recognize — OCR a webcam frame or accept a simulated plate
"""

from flask import Blueprint, jsonify, request

from app.schemas import PlateRecognizeRequest, PlateRecognizeResponse
from app.services.plate_service import recognize_plate, simulate_plate
from app.middleware.auth import require_auth

plate_bp = Blueprint("plate", __name__)


@plate_bp.post("/recognize")
@require_auth
def recognize():
    """
    Recognise a license plate from a base64 image or a directly supplied
    plate number (simulation mode for the demo).

    Request body (JSON) — one of:
        { "image": "<base64 webcam frame>" }
        { "plate_number": "AB-1234" }

    Response (JSON):
        {
            "plate_number": "AB1234",   # null if recognition failed
            "confidence":   0.9,
            "method":       "ocr"       # or "simulation"
        }
    """
    body = PlateRecognizeRequest.model_validate(request.get_json(force=True) or {})

    if body.plate_number:
        # Simulation / manual-entry mode: skip the full pipeline
        result = simulate_plate(body.plate_number)
    else:
        # Full OpenCV + Tesseract pipeline
        result = recognize_plate(body.image)

    response = PlateRecognizeResponse(
        plate_number=result.plate_number,
        confidence=result.confidence,
        method=result.method,
    )
    return jsonify(response.model_dump())
