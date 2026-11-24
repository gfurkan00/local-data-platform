# The Terraform ruleset ships inside tflint, so nothing is downloaded at lint time.
# "all" also enforces typed and documented variables, documented outputs, pinned
# provider versions and no unused declarations.
plugin "terraform" {
  enabled = true
  preset  = "all"
}
