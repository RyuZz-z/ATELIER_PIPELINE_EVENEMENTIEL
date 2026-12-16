# syntax=docker/dockerfile:1

# --- Stage 1 : installe les dépendances dans un venv isolé (pip ne va pas dans l'image finale)
FROM python:3.12.16-slim-trixie AS builder
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build
RUN python -m venv /opt/venv
COPY requirements.txt .
# pip ne sert plus une fois les dépendances installées : on le retire du venv copié (≈ 13 Mo)
RUN /opt/venv/bin/pip install --no-cache-dir -r requirements.txt \
 && /opt/venv/bin/pip uninstall -y pip

# --- Stage 2 : image finale minimale, uniquement le venv et le code
FROM python:3.12.16-slim-trixie
ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY --from=builder /opt/venv /opt/venv
COPY worker.py .
# utilisateur non-root d'UID fixe (même UID que `user: "10001"` dans compose/stack)
USER 10001
EXPOSE 9100
# pas de curl dans l'image slim : on interroge le serveur de métriques avec Python
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:9100/metrics', timeout=2)"]
CMD ["python", "worker.py"]
