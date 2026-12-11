# Multi-stage: build deps in one stage, copy only what runs into a slim final image.
FROM python:3.12-slim AS build
WORKDIR /src
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim
# Install Debian's security fixes. The base image is only rebuilt every few weeks; between rebuilds Debian ships
# fixes (glibc, openssl, zstd...) that Trivy knows about and our CI gate blocks on. Runs as root, before USER.
# rm the package lists afterwards: they're ~20 MB the running app never needs.
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/*
ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION} PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY --from=build /install /usr/local
WORKDIR /app
COPY app ./app
# Non-root numeric UID so Kubernetes "runAsNonRoot" can verify it
USER 10001
EXPOSE 8080
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]

