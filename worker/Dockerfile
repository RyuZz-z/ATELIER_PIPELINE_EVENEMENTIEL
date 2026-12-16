# syntax=docker/dockerfile:1
# TODO(worker): transformer ce Dockerfile en build multi-stage :
#   - stage `builder` : venv /opt/venv + requirements.txt (pip --no-cache-dir) ;
#   - stage final `python:3.12.16-slim-trixie` : uniquement /opt/venv et worker.py ;
#   - utilisateur non-root d'UID fixe 10001 ;
#   - HEALTHCHECK : le serveur de métriques répond sur http://127.0.0.1:9100/metrics.
#   Doc : https://docs.docker.com/build/building/multi-stage/
FROM python:3.12.16-trixie
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY worker.py .
CMD ["python", "worker.py"]
