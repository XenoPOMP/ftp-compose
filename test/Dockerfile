FROM bashkirtsevich/astra-linux:latest AS base
USER root

# Remove old repos
RUN echo "" | tee /etc/apt/sources.list
COPY src/astra.list /etc/apt/sources.list.d/astra.list
RUN apt -o Acquire::AllowInsecureRepositories=true update

# Install deps
RUN apt install -y --allow-unauthenticated \
    docker.io docker-compose \
    wget curl tar jq

# A daemon cannot run inside a build layer, so it is started when the container starts.
COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["tail", "-f", "/dev/null"]