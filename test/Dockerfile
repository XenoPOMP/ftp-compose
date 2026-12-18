FROM bashkirtsevich/astra-linux:latest AS base
USER root
RUN apt update
RUN apt install -y ca-certificates curl
RUN install -m 0755 -d /etc/apt/keyrings
RUN curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
RUN chmod a+r /etc/apt/keyrings/docker.asc
COPY src/docker.sources /etc/apt/sources.list.d/docker.sources
RUN apt update

CMD ["tail", "-f", "/dev/null"]