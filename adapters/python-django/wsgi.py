"""language: Python, file: wsgi.py, runtime: python 3.12, target: Django 5.2"""

import os

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "settings")

from django.core.wsgi import get_wsgi_application  # noqa: E402

application = get_wsgi_application()
