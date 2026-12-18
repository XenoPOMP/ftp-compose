FROM bashkirtsevich/astra-linux:latest AS base
USER root

# Remove old repos
RUN echo "" | tee /etc/apt/sources.list
COPY src/astra.list /etc/apt/sources.list.d/astra.list
RUN apt -o Acquire::AllowInsecureRepositories=true update

# Install deps. docker-compose is pinned to the target's 1.21 line instead of
# apt's default (bullseye has 1.25.0, which is more permissive than the site's
# client and would hide a format rejection here); the trailing check fails the
# build if apt ever stops offering that exact version.
RUN apt install -y --allow-unauthenticated \
    docker.io docker-compose=1.21.0-3 \
    wget curl tar jq \
    && docker-compose --version | grep -q 'version 1\.21\.'

# Copy prod image and untar
COPY src/prod.tar.gz /root/share/prod.tar.gz
RUN mkdir -p /opt/xenopomp/project ; tar -xzf /root/share/prod.tar.gz -C /opt/xenopomp/project

# Switch to project folder before running tests
WORKDIR /opt/xenopomp/project

# Seccomp profile used by STRICT_SECCOMP=1 (see docker-entrypoint.sh). The explicit
# mode matters: a 0600 file here is unreadable once the daemon loads it.
COPY --chmod=0644 src/strict-seccomp.json /etc/docker/strict-seccomp.json

# A daemon cannot run inside a build layer, so it is started when the container starts.
COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
# CMD ["tail", "-f", "/dev/null"]
CMD ["./install.sh"]