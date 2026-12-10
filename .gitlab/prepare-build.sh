#!/usr/bin/env bash
# WildFly resolves org.wildfly.core from the local install of the core tag.
# The json fork is read through the Artifactory mirror in the settings file.
set -euo pipefail

settings=${1:?settings path}
core_version=$(sed -n 's:.*<version.org.wildfly.core>\(.*\)</version.org.wildfly.core>.*:\1:p' pom.xml)
if [ -z "${core_version}" ]; then
  echo "version.org.wildfly.core is missing from the root pom"
  exit 1
fi
if [ -z "${CI_JOB_TOKEN:-}" ]; then
  echo "CI_JOB_TOKEN is required to clone wildfly-core"
  exit 1
fi

# Maven output stays off the job log. A failure prints the tail.
run_quiet() {
  local log status
  log=$(mktemp)
  set +e
  "$@" >"${log}" 2>&1
  status=$?
  set -e
  if [ "${status}" -ne 0 ]; then
    echo "Command failed"
    tail -n 80 "${log}"
    rm -f "${log}"
    exit "${status}"
  fi
  rm -f "${log}"
}

echo "Installing org.wildfly.core ${core_version}"
local_repo="$(pwd)/.m2"
dest=$(mktemp -d)
git clone --depth 1 --branch "${core_version}" \
  "https://gitlab-ci-token:${CI_JOB_TOKEN}@gitlab.com/bravura/projects/sonata/wildfly-core.git" \
  "${dest}"
# The release tag commits the published groupId. This install is the
# org.wildfly.core coordinate the WildFly reactor still resolves.
script_root=$(cd "$(dirname "$0")/.." && pwd)
bash "${script_root}/.github/scripts/restore-core-build-group-id.sh" "${dest}"
# The testsuite server provision is not needed for the WildFly reactor.
# wildfly.provision.skip covers wildfly-maven-plugin. The feature pack still builds.
# Quiet transfer lines. A full Core plus WildFly log otherwise exceeds GitLab's limit.
quiet='-Dorg.slf4j.simpleLogger.log.org.apache.maven.cli.transfer.Slf4jMavenTransferListener=warn'
run_quiet mvn -U -B -s "${settings}" -f "${dest}/pom.xml" -Dmaven.repo.local="${local_repo}" \
  "${quiet}" \
  -Dmaven.compiler.showWarnings=false -Dmaven.compiler.showDeprecation=false \
  -Dquickly install -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true \
  -Dwildfly.provision.skip=true
# Galleon resolves this jar offline and ignores a copy recorded against
# another repository. install-file marks it as a local install.
json_version=$(sed -n 's:.*<version.io.github.martinhickson.jakarta.json>\(.*\)</version.io.github.martinhickson.jakarta.json>.*:\1:p' "${dest}/pom.xml")
json_jar=$(find "${local_repo}" "${HOME}/.m2" "${dest}" -path "*/io/github/martinhickson/jakarta.json/${json_version}/jakarta.json-${json_version}.jar" | head -1)
json_pom=$(find "${local_repo}" "${HOME}/.m2" "${dest}" -path "*/io/github/martinhickson/jakarta.json/${json_version}/jakarta.json-${json_version}.pom" | head -1)
parent_pom=$(find "${local_repo}" "${HOME}/.m2" "${dest}" -path "*/io/github/martinhickson/json/${json_version}/json-${json_version}.pom" | head -1)
if [ -z "${json_jar}" ] || [ -z "${json_pom}" ] || [ -z "${parent_pom}" ]; then
  echo "Could not find the resolved json fork ${json_version}"
  find "${local_repo}" "${HOME}/.m2" "${dest}" -path '*/io/github/martinhickson/*' -type f | head
  exit 1
fi
echo "Reinstalling ${json_jar}"
stage=$(mktemp -d)
cp "${parent_pom}" "${stage}/json.pom"
cp "${json_jar}" "${stage}/jakarta.json.jar"
cp "${json_pom}" "${stage}/jakarta.json.pom"
rm -rf "$(dirname "${json_jar}")" "$(dirname "${parent_pom}")" "${dest}"
run_quiet mvn -B -s "${settings}" -Dmaven.repo.local="${local_repo}" \
  org.apache.maven.plugins:maven-install-plugin:3.1.2:install-file \
  -Dfile="${stage}/json.pom" \
  -DgroupId=io.github.martinhickson -DartifactId=json -Dversion="${json_version}" -Dpackaging=pom
run_quiet mvn -B -s "${settings}" -Dmaven.repo.local="${local_repo}" \
  org.apache.maven.plugins:maven-install-plugin:3.1.2:install-file \
  -Dfile="${stage}/jakarta.json.jar" \
  -DpomFile="${stage}/jakarta.json.pom" \
  -DgroupId=io.github.martinhickson -DartifactId=jakarta.json -Dversion="${json_version}" -Dpackaging=jar
rm -rf "${stage}"

echo "Install the WildFly parent before the reactor"
run_quiet mvn -B -s "${settings}" -Dmaven.repo.local="${local_repo}" -N install \
  "${quiet}" \
  -Dmaven.compiler.showWarnings=false -Dmaven.compiler.showDeprecation=false \
  -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true
