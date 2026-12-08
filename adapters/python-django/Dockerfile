# language: Dockerfile, target: python-django
FROM python:3.12-slim-bookworm

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    DJANGO_SETTINGS_MODULE=settings \
    WEB_CONCURRENCY=4 \
    THREADS=8 \
    PORT=8080

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY settings.py urls.py wsgi.py views.py ./

EXPOSE 8080

# gthread workers: Django is synchronous, so the concurrency has to come from
# threads inside a worker rather than from the event loop. --access-logfile
# /dev/null keeps request logging off during measurement.
CMD ["sh", "-c", "exec gunicorn wsgi:application --bind 0.0.0.0:${PORT:-8080} --workers ${WEB_CONCURRENCY:-4} --worker-class gthread --threads ${THREADS:-8} --keep-alive 65 --access-logfile /dev/null --error-logfile - --log-level warning"]
