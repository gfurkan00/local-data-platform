locals {
  # One role per database, named after it. Adding a database is one more entry here.
  databases = {
    orchestrator = var.orchestrator_db_name
    warehouse    = var.warehouse_db_name
  }
}

# No special characters: the value travels through shell, URLs and connection strings.
resource "random_password" "db" {
  for_each = local.databases

  length  = 32
  special = false
}

resource "postgresql_role" "db" {
  for_each = local.databases

  name     = each.value
  login    = true
  password = random_password.db[each.key].result
}

resource "postgresql_database" "db" {
  for_each = local.databases

  name  = each.value
  owner = postgresql_role.db[each.key].name
}

# By default PostgreSQL lets every role connect to every database (CONNECT is granted
# to PUBLIC). Revoking it on the two application databases is what keeps each user out
# of the other one: the owner keeps its rights, everybody else is refused. The built-in
# `postgres` and `template1` databases keep the PostgreSQL default.
resource "postgresql_grant" "revoke_public" {
  for_each = local.databases

  database    = postgresql_database.db[each.key].name
  role        = "public"
  object_type = "database"
  privileges  = []
}
