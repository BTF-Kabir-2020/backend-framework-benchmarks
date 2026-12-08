# language: Dockerfile, target: python-fastapi
#
# *pip pins are exact so a rebuild produces the same wheels; the base image tag
#  is the bookworm-slim 3.12 line, which is the glibc build — alpine would swap
#  musl in and make the libc a second variable next to the framework.*
FROM python:3.12-slim-bookworm

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    WEB_CONCURRENCY=4 \
    PORT=8080

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py ./

EXPOSE 8080

# One worker per process, uvloop + httptools. --no-access-log keeps request
# logging off during measurement, as the contract requires.
CMD ["sh", "-c", "exec uvicorn main:app --host 0.0.0.0 --port ${PORT:-8080} --workers ${WEB_CONCURRENCY:-4} --loop uvloop --http httptools --no-access-log --log-level warning"]
