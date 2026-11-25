FROM python:3.12-slim
WORKDIR /srv
COPY backend/requirements-dev.txt backend/requirements.txt backend/
RUN pip install --no-cache-dir -r backend/requirements-dev.txt
COPY db db
COPY backend backend
COPY tests tests
COPY pytest.ini .
ENV MSLU_DB_DIR=/srv/db PYTHONUNBUFFERED=1
WORKDIR /srv/backend
EXPOSE 8000
# MSLU_API_WORKERS — процессов API (по одному на ядро). Один процесс Python упирается в одно ядро
# (нагрузочный тест Т2, docs/load-test-report.md). Больше одного — только с ключом JWT из файла.
ENV MSLU_API_WORKERS=1
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers ${MSLU_API_WORKERS}"]
