"""
SmartPark v2 — Flask application factory.

Usage:
    # Development
    flask --app run:app run --debug

    # Production
    gunicorn "run:app"
"""

from __future__ import annotations

import logging
import os

from flask import Flask

from app.config import config
from app.extensions import cors
from app.middleware.error_handlers import register_error_handlers


def create_app(config_name: str | None = None) -> Flask:
    """
    Application factory pattern — creates and fully configures the Flask app.

    Args:
        config_name: Key into the config dict ("default" | "testing").
                     Falls back to the FLASK_CONFIG env var, then "default".

    Returns:
        A fully wired Flask application instance.
    """
    if config_name is None:
        config_name = os.environ.get("FLASK_CONFIG", "default")

    app = Flask(__name__)

    # -------------------------------------------------------------------------
    # 1. Load configuration (raises KeyError immediately if required vars absent)
    # -------------------------------------------------------------------------
    cfg = config[config_name]
    app.config.from_object(cfg)

    # -------------------------------------------------------------------------
    # 2. Configure logging — output to stdout (12-Factor App)
    # -------------------------------------------------------------------------
    logging.basicConfig(
        level=app.config.get("LOG_LEVEL", "INFO"),
        format="%(asctime)s [%(levelname)s] %(name)s — %(message)s",
        datefmt="%Y-%m-%dT%H:%M:%S",
    )

    # -------------------------------------------------------------------------
    # 3. Initialise extensions
    #    CORS: allow only the configured frontend origin, never "*"
    # -------------------------------------------------------------------------
    cors.init_app(
        app,
        origins=[app.config["FRONTEND_URL"]],
        supports_credentials=True,          # needed for HttpOnly cookie auth
        allow_headers=["Content-Type", "Authorization"],
        methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    )

    # -------------------------------------------------------------------------
    # 4. Register blueprints
    # -------------------------------------------------------------------------
    from app.blueprints.plate import plate_bp
    from app.blueprints.gate import gate_bp
    from app.blueprints.geo import geo_bp

    app.register_blueprint(plate_bp, url_prefix="/api/plate")
    app.register_blueprint(gate_bp, url_prefix="/api/gate")
    app.register_blueprint(geo_bp, url_prefix="/api/geo")

    # -------------------------------------------------------------------------
    # 5. Register global error handlers
    # -------------------------------------------------------------------------
    register_error_handlers(app)

    app.logger.info("SmartPark Flask microservice started (config=%s)", config_name)
    return app
