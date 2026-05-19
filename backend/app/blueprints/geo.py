"""
SmartPark v2 — Geo blueprint.

Routes:
    GET  /api/geo/ping       — health check (no auth required)
    POST /api/geo/geofence   — check if user GPS is within parking lot radius
"""

from flask import Blueprint, jsonify, request

from app.schemas import GeofenceRequest, GeofenceResponse
from app.services.geo_service import check_geofence
from app.middleware.auth import require_auth

geo_bp = Blueprint("geo", __name__)


@geo_bp.get("/ping")
def ping():
    """
    Health check endpoint. The React app calls this on startup to confirm
    the Flask microservice is reachable before enabling GPS features.

    Returns:
        200 { "status": "ok", "service": "smartpark-geo" }
    """
    return jsonify({"status": "ok", "service": "smartpark-geo"})


@geo_bp.post("/geofence")
@require_auth
def geofence():
    """
    Check whether the user's current GPS position is inside the parking lot
    geofence radius.

    Request body (JSON):
        {
            "latitude":  32.3094,
            "longitude": 35.0109,
            "user_id":   "uuid-string"
        }

    Response (JSON):
        {
            "is_inside":   true,
            "distance_m":  147.3,
            "radius_m":    300.0
        }
    """
    body = GeofenceRequest.model_validate(request.get_json(force=True) or {})
    result = check_geofence(body.latitude, body.longitude)

    response = GeofenceResponse(
        is_inside=result.is_inside,
        distance_m=result.distance_m,
        radius_m=result.radius_m,
    )
    return jsonify(response.model_dump())
