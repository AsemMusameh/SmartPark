"""
SmartPark v2 — Flask configuration.

Reads exclusively from environment variables. Required variables raise KeyError
immediately at import time if missing — the app refuses to start rather than
silently running with bad defaults.

12-Factor App principle: store config in the environment, not in code.
"""

import os


class Config:
    # -------------------------------------------------------------------------
    # Required — app will NOT start if these are absent from the environment
    # -------------------------------------------------------------------------
    SECRET_KEY: str = os.environ["FLASK_SECRET_KEY"]
    SUPABASE_URL: str = os.environ["SUPABASE_URL"]
    SUPABASE_SERVICE_KEY: str = os.environ["SUPABASE_SERVICE_KEY"]
    FRONTEND_URL: str = os.environ["FRONTEND_URL"]

    # -------------------------------------------------------------------------
    # Optional — sensible defaults provided
    # -------------------------------------------------------------------------
    # GPS coordinates of the parking facility (PTUK-area default)
    PARKING_LAT: float = float(os.environ.get("PARKING_LAT", "32.3094"))
    PARKING_LNG: float = float(os.environ.get("PARKING_LNG", "35.0109"))

    # Arrival detection radius in metres
    GEOFENCE_RADIUS_M: float = float(os.environ.get("GEOFENCE_RADIUS_M", "300"))

    # Billing
    PRICE_PER_HOUR: float = float(os.environ.get("PRICE_PER_HOUR", "2.50"))

    # Debug mode — NEVER set to 1 in production
    DEBUG: bool = os.environ.get("FLASK_DEBUG", "0") == "1"

    # Logging
    LOG_LEVEL: str = os.environ.get("LOG_LEVEL", "DEBUG" if DEBUG else "INFO")


class TestingConfig(Config):
    """Override for pytest runs — does not hit the real Supabase project."""
    TESTING: bool = True
    DEBUG: bool = True
    SUPABASE_URL: str = os.environ.get("SUPABASE_URL", "http://localhost:54321")
    SUPABASE_SERVICE_KEY: str = os.environ.get("SUPABASE_SERVICE_KEY", "test-key")
    FRONTEND_URL: str = "http://localhost:5173"


# Registry used by create_app()
config: dict = {
    "default": Config,
    "testing": TestingConfig,
}
