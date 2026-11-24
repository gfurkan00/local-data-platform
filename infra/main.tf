# Talks to the Docker endpoint of the current environment: DOCKER_HOST if set,
# otherwise the local socket.
provider "docker" {}

# A user-defined bridge gives the containers a network of their own and DNS names on it
# (minio, postgres), which is how a future orchestrator container will reach them.
# Not `internal = true`: Docker does not publish ports of internal networks, and the
# stack must be reachable on 9000, 9001 and 5432.
resource "docker_network" "this" {
  name   = "${var.project}-net"
  driver = "bridge"
}
