"""
SmartPark v2 — WSGI entrypoint.

Development:
    flask --app run:app run --debug --port 5000

Production (gunicorn):
    gunicorn "run:app" --bind 0.0.0.0:5000 --workers 2 --threads 2

The .env file is loaded here (before create_app) so all os.environ reads
inside config.py see the values from the file.
"""

from dotenv import load_dotenv

# Load .env before importing the app factory — config.py reads os.environ at
# import time, so the order matters.
load_dotenv()

from app import create_app  # noqa: E402 (import after load_dotenv is intentional)

app = create_app()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=app.config["DEBUG"])
