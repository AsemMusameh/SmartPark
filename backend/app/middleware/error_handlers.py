"""
Global error handlers for the SmartPark Flask microservice.

Every error the API returns is a JSON object:
  { "error": "<human message>", "code": "<machine string>", "details": ... }

This guarantees the React frontend never receives an HTML error page,
which would break JSON.parse() in every api/ function.
"""

import logging

from flask import Flask, jsonify
from pydantic import ValidationError

logger = logging.getLogger(__name__)


def register_error_handlers(app: Flask) -> None:
    """Attach all error handlers to the Flask app instance."""

    @app.errorhandler(ValidationError)
    def handle_validation_error(exc: ValidationError):
        """Pydantic v2 validation failure — bad request body."""
        return (
            jsonify({
                "error": "Invalid request data",
                "code": "VALIDATION_ERROR",
                "details": exc.errors(include_url=False),
            }),
            422,
        )

    @app.errorhandler(400)
    def bad_request(exc):
        return jsonify({"error": str(exc.description), "code": "BAD_REQUEST"}), 400

    @app.errorhandler(401)
    def unauthorized(exc):
        return jsonify({"error": "Authentication required", "code": "UNAUTHORIZED"}), 401

    @app.errorhandler(403)
    def forbidden(exc):
        return jsonify({"error": "Access denied", "code": "FORBIDDEN"}), 403

    @app.errorhandler(404)
    def not_found(exc):
        return jsonify({"error": "Resource not found", "code": "NOT_FOUND"}), 404

    @app.errorhandler(405)
    def method_not_allowed(exc):
        return jsonify({"error": "Method not allowed", "code": "METHOD_NOT_ALLOWED"}), 405

    @app.errorhandler(429)
    def too_many_requests(exc):
        return jsonify({"error": "Too many requests", "code": "RATE_LIMITED"}), 429

    @app.errorhandler(500)
    def internal_error(exc):
        # Log the full traceback server-side; never expose it to the client
        logger.exception("Internal server error: %s", exc)
        return jsonify({"error": "Internal server error", "code": "INTERNAL_ERROR"}), 500
