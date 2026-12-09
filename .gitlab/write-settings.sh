#!/usr/bin/env bash
# Settings for the GitLab jobs. Repository id "github" is the json fork.
# GitLab resolves that id from ext-release-local. Deploy uses server id "central".
set -euo pipefail

if [ -z "${JFA_USER:-}" ] || [ -z "${JFA_PASS:-}" ]; then
  echo "JFA_USER and JFA_PASS are required. They are the Artifactory group variables."
  exit 1
fi

dest=${1:?settings path}
repo_url=https://repoaws.bravurasolutions.net/artifactory/ext-release-local
case "$repo_url" in
  *libs-release*)
    echo "Refusing a product repository"
    exit 1
    ;;
esac

{
  printf '%s\n' '<settings>' '  <servers>'
  for id in github central; do
    printf '%s\n' '    <server>' "      <id>${id}</id>" '      <username>'
    printf '%s' "${JFA_USER}"
    printf '%s\n' '</username>' '      <password><![CDATA['
    printf '%s' "${JFA_PASS}"
    printf '%s\n' ']]></password>' '    </server>'
  done
  printf '%s\n' '  </servers>' '  <mirrors>' '    <mirror>' '      <id>github</id>' '      <mirrorOf>github</mirrorOf>' '      <url>'
  printf '%s' "${repo_url}"
  printf '%s\n' '</url>' '    </mirror>' '  </mirrors>' '</settings>'
} > "${dest}"
chmod 600 "${dest}"
echo "maven settings mirror id=github url=${repo_url}"
