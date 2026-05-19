"""
SmartPark v2 — GPS geofence service.

Uses the Haversine formula to compute great-circle distance between two GPS
coordinates. Returns whether the user is within the configured radius of the
parking facility.

SRP: pure math + config read. No Flask request/response logic here.
"""

from __future__ import annotations

import math
import logging
from dataclasses import dataclass

from flask import current_app

logger = logging.getLogger(__name__)

EARTH_RADIUS_M: float = 6_371_000  # mean Earth radius in metres


@dataclass
class GeofenceResult:
    is_inside: bool
    distance_m: float
    radius_m: float


def check_geofence(user_lat: float, user_lng: float) -> GeofenceResult:
    """
    Determine whether a GPS coordinate lies within the parking lot geofence.

    Args:
        user_lat: User's current latitude in decimal degrees.
        user_lng: User's current longitude in decimal degrees.

    Returns:
        GeofenceResult with is_inside flag, distance to facility, and radius.
    """
    parking_lat: float = current_app.config["PARKING_LAT"]
    parking_lng: float = current_app.config["PARKING_LNG"]
    radius_m: float = current_app.config["GEOFENCE_RADIUS_M"]

    distance = haversine_distance(user_lat, user_lng, parking_lat, parking_lng)
    is_inside = distance <= radius_m

    logger.debug(
        "Geofence check: user=(%.6f, %.6f) parking=(%.6f, %.6f) dist=%.1fm radius=%.1fm inside=%s",
        user_lat, user_lng, parking_lat, parking_lng, distance, radius_m, is_inside,
    )

    return GeofenceResult(
        is_inside=is_inside,
        distance_m=round(distance, 1),
        radius_m=radius_m,
    )


def haversine_distance(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """
    Compute the great-circle distance between two GPS points in metres.

    This is the Haversine formula — the standard for GPS distance calculations.
    Error is < 0.5% for distances under 1 km (well within parking lot range).

    Args:
        lat1, lng1: First point in decimal degrees.
        lat2, lng2: Second point in decimal degrees.

    Returns:
        Distance in metres (float).
    """
    φ1 = math.radians(lat1)
    φ2 = math.radians(lat2)
    Δφ = math.radians(lat2 - lat1)
    Δλ = math.radians(lng2 - lng1)

    a = (
        math.sin(Δφ / 2) ** 2
        + math.cos(φ1) * math.cos(φ2) * math.sin(Δλ / 2) ** 2
    )
    c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))

    return EARTH_RADIUS_M * c
