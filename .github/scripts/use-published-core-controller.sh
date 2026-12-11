#!/usr/bin/env bash
# wildfly-legacy-versions 9.0.0.Final depends on
# org.wildfly.core:wildfly-controller:3.0.10.Final. Point model-test at the
# controller in this checkout. Does not commit.
# Usage: use-published-core-controller.sh <core-tree>
set -euo pipefail

root="${1:?core tree required}"
pom="${root}/model-test/pom.xml"
if [ ! -f "${pom}" ]; then
  echo "model-test POM is missing: ${pom}"
  exit 1
fi

if grep -q '<artifactId>wildfly-controller</artifactId>' "${pom}"; then
  echo "model-test already depends on wildfly-controller"
  exit 0
fi

if ! grep -q '<artifactId>wildfly-legacy-versions</artifactId>' "${pom}"; then
  echo "model-test does not depend on wildfly-legacy-versions"
  exit 1
fi

awk '
  /<artifactId>wildfly-legacy-versions<\/artifactId>/ {
    print
    print "            <exclusions>"
    print "                <exclusion>"
    print "                    <groupId>org.wildfly.core</groupId>"
    print "                    <artifactId>wildfly-controller</artifactId>"
    print "                </exclusion>"
    print "            </exclusions>"
    legacy = 1
    next
  }
  legacy && /<\/dependencies>/ {
    print "        <dependency>"
    print "            <groupId>io.github.martinhickson</groupId>"
    print "            <artifactId>wildfly-controller</artifactId>"
    print "        </dependency>"
    legacy = 0
  }
  { print }
' "${pom}" > "${pom}.controller"
mv "${pom}.controller" "${pom}"

if ! grep -q '<artifactId>wildfly-controller</artifactId>' "${pom}"; then
  echo "model-test is missing io.github.martinhickson:wildfly-controller"
  exit 1
fi
if ! grep -q '<groupId>org.wildfly.core</groupId>' "${pom}"; then
  echo "model-test is missing the wildfly-controller exclusion"
  exit 1
fi
echo "model-test now depends on io.github.martinhickson:wildfly-controller"

# The license summary and the feature-pack group still name org.wildfly.core.
# Leave the model-test exclusion alone: that coordinate is inside the legacy jar.
find "${root}" -name '*.xml' -not -path '*/model-test/*' -print0 |
  while IFS= read -r -d '' file; do
    if grep -q 'org\.wildfly\.core' "$file"; then
      sed -i \
        -e 's|<groupId>org\.wildfly\.core</groupId>|<groupId>io.github.martinhickson</groupId>|g' \
        -e 's|name="org\.wildfly\.core"|name="io.github.martinhickson"|g' \
        -e 's|group-id="org\.wildfly\.core"|group-id="io.github.martinhickson"|g' \
        "$file"
    fi
  done

if grep -R -n --include='*.xml' -E '<groupId>org\.wildfly\.core</groupId>|name="org\.wildfly\.core"|group-id="org\.wildfly\.core"' "${root}" | grep -v '/model-test/'; then
  echo "A Core coordinate still says org.wildfly.core"
  exit 1
fi
echo "Core feature-pack coordinates now use io.github.martinhickson"
