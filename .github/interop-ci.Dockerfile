# Assemble a test-only dual-language environment. Both base images use Debian
# bookworm; reuse the locally built merchant CI Ruby image and its exact gems.
ARG RUBY_IMAGE=ap2-merchant-ci
FROM python:3.11.18-bookworm AS pinned-python
COPY interop-python-requirements.lock /tmp/interop-python-requirements.lock
RUN python3.11 -m pip --isolated install --disable-pip-version-check --no-cache-dir --force-reinstall \
    --index-url https://pypi.org/simple --only-binary=:all: --require-hashes \
    -r /tmp/interop-python-requirements.lock && python3.11 -m pip check
FROM ${RUBY_IMAGE}
COPY --from=pinned-python /usr/local/bin/python3.11 /usr/local/bin/
COPY --from=pinned-python /usr/local/lib/libpython3.11.so* /usr/local/lib/
COPY --from=pinned-python /usr/local/lib/python3.11/ /usr/local/lib/python3.11/
RUN ldconfig && python3.11 -m pip check
WORKDIR /src
