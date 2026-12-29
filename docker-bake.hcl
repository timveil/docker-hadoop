# Builds every image for amd64 and arm64:
#
#   docker buildx bake                       # build only
#   TAG=v2026.12 docker buildx bake --push   # what the release workflow runs

variable "TAG" {
  default = "latest"
}

variable "REGISTRY" {
  default = "ghcr.io/timveil/docker-hadoop"
}

group "default" {
  targets = ["image"]
}

target "image" {
  name   = image
  matrix = {
    image = ["namenode", "datanode", "resourcemanager", "nodemanager", "historyserver", "metastore", "hiveserver2"]
  }
  context   = "images"
  target    = image
  platforms = ["linux/amd64", "linux/arm64"]
  tags      = distinct(["${REGISTRY}/${image}:${TAG}", "${REGISTRY}/${image}:latest"])
  labels = {
    "org.opencontainers.image.source"      = "https://github.com/timveil/docker-hadoop"
    "org.opencontainers.image.description" = "docker-hadoop ${image}: Hadoop 3.4.3, Hive 4.2.1, Tez 0.10.5, Java 21"
  }
}
