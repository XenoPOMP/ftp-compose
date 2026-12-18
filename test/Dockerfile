FROM bashkirtsevich/astra-linux:latest AS base
USER root

# Remove old repos
RUN echo "" | tee /etc/apt/sources.list
COPY src/astra.list /etc/apt/sources.list.d/astra.list
RUN apt -o Acquire::AllowInsecureRepositories=true update

# Install new deps
RUN apt install -y --allow-unauthenticated docker.io docker-compose

# Setup docker
# RUN /etc/init.d/docker start

CMD ["tail", "-f", "/dev/null"]