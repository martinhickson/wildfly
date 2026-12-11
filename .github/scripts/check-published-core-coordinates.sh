#!/usr/bin/env bash
# Fail when a published Core coordinate still says org.wildfly.core.
# Java packages and the version.org.wildfly.core property are not coordinates.
# The package org.wildfly.core.wildfly-cli.shaded stays: WfInstallPlugin looks
# that name up literally, and the CLI build renames the generated package to it.
# Usage: check-published-core-coordinates.sh
set -euo pipefail

files=$(mktemp)
hits=$(mktemp)
find . -type f \( -name '*.xml' -o -name '*.yaml' -o -name '*.yml' -o -name '*.properties' -o -name '*.java' -o -name '*.adoc' \) \
  -not -path './.git/*' -not -path '*/target/*' -print0 > "${files}"

xargs -0 grep -n -E \
  '<groupId>org\.wildfly\.core</groupId>|org\.wildfly\.core:|name="org\.wildfly\.core"|org\.wildfly\.core\.wildfly-elytron-tool-wrapper\.shaded' \
  < "${files}" > "${hits}" || true

if [ -s "${hits}" ]; then
  echo "Core coordinates still use org.wildfly.core:"
  cat "${hits}"
  rm -f "${files}" "${hits}"
  exit 1
fi

packages=$(xargs -0 grep -c 'org\.wildfly\.core\.[A-Za-z]' < "${files}" | awk -F: '{ s += $NF } END { print s + 0 }' || true)
properties=$(xargs -0 grep -c 'version\.org\.wildfly\.core' < "${files}" | awk -F: '{ s += $NF } END { print s + 0 }' || true)

echo "Core coordinate gate passed. Left Java package references: ${packages}. Left version.org.wildfly.core references: ${properties}."
rm -f "${files}" "${hits}"
