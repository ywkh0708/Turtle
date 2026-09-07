# Docker Hub is often inaccessible from mainland-China servers. This mirror
# keeps production builds reachable there; replace it if your registry differs.
FROM docker.m.daocloud.io/library/python:3.11-slim

WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -i https://mirrors.aliyun.com/pypi/simple -r requirements.txt
COPY app ./app

ENV PORT=8000
# Production: set DATABASE_URL (Postgres) and a strong JWT_SECRET.
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
