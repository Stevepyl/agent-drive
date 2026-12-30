variable "IMAGE" {
  default = "agent-drive-server:latest"
}

variable "MIGRATION_IMAGE" {
  default = "ghcr.io/stevepyl/agent-drive-migration:local"
}

variable "MIGRATION_PLATFORMS" {
  default = "linux/amd64,linux/arm64"
}

variable "VERSION" {
  default = "dev"
}

variable "GIT_HASH" {
  default = "unknown"
}

variable "GIT_BRANCH" {
  default = "unknown"
}

variable "BUILD_TIME" {
  default = "unknown"
}

group "default" {
  targets = ["server", "migration"]
}

target "_buildinfo" {
  dockerfile = "Dockerfile"
  args = {
    VERSION    = VERSION
    GIT_HASH   = GIT_HASH
    GIT_BRANCH = GIT_BRANCH
    BUILD_TIME = BUILD_TIME
  }
}

target "server" {
  inherits = ["_buildinfo"]
  target   = "server"
  tags     = [IMAGE]
}

target "migration" {
  inherits = ["_buildinfo"]
  target   = "migration"
  tags     = [MIGRATION_IMAGE]
}

target "migration-multi" {
  inherits  = ["migration"]
  platforms = split(",", MIGRATION_PLATFORMS)
}
