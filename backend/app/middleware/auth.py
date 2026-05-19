"""
Supabase JWT verification middleware.

Decorated routes require a valid Supabase access token in the
Authorization header:  Authorization: Bearer <token>

The token is verified by calling the Supabase Auth API with the
service role key — this avoids embedding the JWT secret in Flask.

Usage:
    from app.middleware.auth import require_auth

    @bp.route("/protected")
    @require_auth
    def protected_route():
        user_id = g.user_id   # available after @require_auth
        ...
"""

import logging
from functools import wraps

from flask import current_app, g, jsonify, request
from supabase import create_client

logger = logging.getLogger(__name__)


def _get_supabase():
    """Return a Supabase admin client (service role — bypasses RLS)."""
    return create_client(
        current_app.config["SUPABASE_URL"],
        current_app.config["SUPABASE_SERVICE_KEY"],
    )


def require_auth(f):
    """
    Route decorator that validates the Supabase Bearer token.

    On success, sets:
        g.user_id  — UUID string of the authenticated user
        g.user     — full user object from Supabase Auth

    On failure, returns 401 JSON immediately.
    """
    @wraps(f)
    def decorated(*args, **kwargs):
        auth_header = request.headers.get("Authorization", "")
        if not auth_header.startswith("Bearer "):
            return jsonify({"error": "Missing Bearer token", "code": "UNAUTHORIZED"}), 401

        token = auth_header.split(" ", 1)[1]

        try:
            supabase = _get_supabase()
            response = supabase.auth.get_user(token)
            if response.user is None:
                raise ValueError("No user returned")
            g.user = response.user
            g.user_id = response.user.id
        except Exception as exc:
            logger.warning("Auth token validation failed: %s", exc)
            return jsonify({"error": "Invalid or expired token", "code": "UNAUTHORIZED"}), 401

        return f(*args, **kwargs)

    return decorated
