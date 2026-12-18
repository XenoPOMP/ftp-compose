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

# Copy prod image and untar
COPY src/prod.tar.gz /root/share/prod.tar.gz
RUN mkdir -p /opt/xenopomp/project ; tar -xzf /root/share/prod.tar.gz -C /opt/xenopomp/project

# Switch to project folder before running tests
WORKDIR /opt/xenopomp/project

# A daemon cannot run inside a build layer, so it is started when the container starts.
COPY --chmod=0755 docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["./install.sh"]