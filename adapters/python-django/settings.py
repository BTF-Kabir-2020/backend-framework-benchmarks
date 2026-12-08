"""language: Python, file: settings.py, runtime: python 3.12, target: Django 5.2

Minimal settings: no apps, no middleware, no templates. The four contract routes
are plain views, so every layer Django would add (sessions, CSRF, messages) is a
cost with no benefit here — and leaving them off keeps this comparable to the
other adapters, which also run without a middleware stack.

CONN_MAX_AGE = None makes Django keep each worker's connection open, which is
Django's documented way to enable persistent connections. That matters: with a
new connection per request PostgreSQL forks a backend and runs a SCRAM handshake
every time, and that dominated W3 on the PHP baseline.
"""

import os

SECRET_KEY = "bench-only-not-a-secret"
DEBUG = False
ALLOWED_HOSTS = ["*"]

INSTALLED_APPS = []
MIDDLEWARE = []
ROOT_URLCONF = "urls"
WSGI_APPLICATION = "wsgi.application"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ.get("DB_DATABASE", "bench"),
        "USER": os.environ.get("DB_USERNAME", "bench"),
        "PASSWORD": os.environ.get("DB_PASSWORD", "bench"),
        "HOST": os.environ.get("DB_HOST", "db"),
        "PORT": os.environ.get("DB_PORT", "5432"),
        "CONN_MAX_AGE": None,
        "ATOMIC_REQUESTS": False,
        "AUTOCOMMIT": True,
    }
}

USE_TZ = True
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
