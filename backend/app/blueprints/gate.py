"""
SmartPark v2 — Gate control blueprint.

Routes:
    POST /api/gate/check — decide Open or Deny for a scanned plate
"""

from flask import Blueprint, jsonify, request

from app.schemas import GateCheckRequest, GateCheckResponse
from app.services.gate_service import check_gate
from app.middleware.auth import require_auth

gate_bp = Blueprint("gate", __name__)


@gate_bp.post("/check")
@require_auth
def check():
    """
    Evaluate whether the parking gate should open for the given plate number.

    The gate UI calls this immediately after plate recognition. Flask looks up
    the plate in Supabase, checks for an active reservation, and writes a
    gate_log row regardless of the decision.

    Request body (JSON):
        {
            "plate_number": "AB1234",
            "gate_type":    "Entry"     # or "Exit"
        }

    Response (JSON):
        {
            "action":       "Opened",   # or "Denied"
            "reason":       "Welcome (VIP), Habeeb Mazooz",
            "plate_number": "AB1234",
            "vehicle_id":   "uuid",
            "user_name":    "Habeeb Mazooz"
        }
    """
    body = GateCheckRequest.model_validate(request.get_json(force=True) or {})
    decision = check_gate(body.plate_number, body.gate_type)

    response = GateCheckResponse(
        action=decision.action,
        reason=decision.reason,
        plate_number=decision.plate_number,
        vehicle_id=decision.vehicle_id,
        user_name=decision.user_name,
    )

    # HTTP 200 for both Opened and Denied — the action field carries the result.
    # Using 4xx for "Denied" would conflate a business decision with an API error.
    return jsonify(response.model_dump())
