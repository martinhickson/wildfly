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

echo "Installing org.wildfly.core ${core_version}"
dest=$(mktemp -d)
git clone --depth 1 --branch "${core_version}" \
  "https://gitlab-ci-token:${CI_JOB_TOKEN}@gitlab.com/bravura/projects/sonata/wildfly-core.git" \
  "${dest}"
# The testsuite server provision is not needed for the WildFly reactor.
# wildfly.provision.skip covers wildfly-maven-plugin. The feature pack still builds.
# Quiet transfer lines. A full Core plus WildFly log otherwise exceeds GitLab's limit.
quiet='-Dorg.slf4j.simpleLogger.log.org.apache.maven.cli.transfer.Slf4jMavenTransferListener=warn'
mvn -U -B -s "${settings}" -f "${dest}/pom.xml" -Dmaven.repo.local=./.m2 \
  "${quiet}" \
  -Dquickly install -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true \
  -Dwildfly.provision.skip=true
rm -rf "${dest}"

echo "Install the WildFly parent before the reactor"
mvn -B -s "${settings}" -Dmaven.repo.local=./.m2 -N install \
  "${quiet}" \
  -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true
