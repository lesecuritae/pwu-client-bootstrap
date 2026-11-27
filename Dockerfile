FROM python:3.13-alpine@sha256:540c7d91f98ff6880174c40e99067bf5941eb54d818a7a5e094d188b196a934d AS package
WORKDIR /src
COPY package_client.py ./
COPY bootstrap/ ./bootstrap/
COPY privacy-engine/ ./privacy-engine/
ARG PWU_SERVER_URL=""
RUN python package_client.py /out --server-url "$PWU_SERVER_URL"

FROM python:3.13-alpine@sha256:540c7d91f98ff6880174c40e99067bf5941eb54d818a7a5e094d188b196a934d
LABEL org.opencontainers.image.source="https://github.com/lesecuritae/pwu-client-bootstrap"
LABEL org.opencontainers.image.description="Downloads for a self-hosted Windows and Office update client bootstrap"
COPY --from=package /out/ /srv/bootstrap/
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=20s --timeout=3s CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/bootstrap.ps1"]
CMD ["python", "-m", "http.server", "8080", "--directory", "/srv/bootstrap"]
