#!/usr/bin/env bash
# Manual release dispatch. Same Artifactory host and credentials as the
# shared Artifactory job: JFA_USER and JFA_PASS against repoaws.
set -euo pipefail

if [ -z "${JFA_USER:-}" ] || [ -z "${JFA_PASS:-}" ]; then
  echo "JFA_USER and JFA_PASS are required. They are the Artifactory group variables."
  exit 1
fi
if [ -z "${RELEASE_VERSION:-}" ]; then
  echo "RELEASE_VERSION is required. Set it when you run the pipeline."
  exit 1
fi

echo "Release version ${RELEASE_VERSION}"
mvn -B -e versions:set -DnewVersion="${RELEASE_VERSION}" -DgenerateBackupPoms=false
version=$(mvn -B -ntp help:evaluate -Dexpression=project.version -q -DforceStdout)
if [ "$version" != "${RELEASE_VERSION}" ]; then
  echo "Version mismatch. Expected ${RELEASE_VERSION}, got ${version}"
  exit 1
fi

echo "Install the release before uploading it"
mvn -U -B -e -Dquickly install -Drelease=true -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true

repo="central::default::https://repoaws.bravurasolutions.net/artifactory/ext-release-local"
case "$repo" in
  *libs-release*)
    echo "Refusing a product repository"
    exit 1
    ;;
esac
echo "deploy repository id=central url=https://repoaws.bravurasolutions.net/artifactory/ext-release-local"
grep -m1 '<groupId>' pom.xml

settings=$(mktemp)
chmod 600 "${settings}"
trap 'rm -f "${settings}"' EXIT
{
  printf '%s\n' '<settings>' '  <servers>' '    <server>' '      <id>central</id>' '      <username>'
  printf '%s' "${JFA_USER}"
  printf '%s\n' '</username>' '      <password><![CDATA['
  printf '%s' "${JFA_PASS}"
  printf '%s\n' ']]></password>' '    </server>' '  </servers>' '</settings>'
} > "${settings}"

echo "---- deploy to ${repo} ----"
mvn -B -e -s "${settings}" -Dmaven.repo.local=./.m2 \
  deploy -DskipTests=true -DnoCompile -Denforcer.skip=true -Dcheckstyle.skip=true -DdeployAtEnd=true \
  -DaltDeploymentRepository="${repo}" \
  -DretryFailedDeploymentCount=10
