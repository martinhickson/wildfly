#!/usr/bin/env bash
# wildfly-legacy-versions 9.0.0.Final depends on
# org.wildfly.core:wildfly-controller:3.0.10.Final. Point model-test at the
# controller in this checkout. WfInstallPlugin also looks up the shaded CLI
# package by the literal name org.wildfly.core.wildfly-cli.shaded. Does not commit.
# Usage: use-published-core-controller.sh <core-tree>
set -euo pipefail

root="${1:?core tree required}"

# The shaded descriptor is generated as {groupId}.wildfly-cli.shaded. The
# install plugin does not read that name. Rename the package after it is
# generated so config generation finds the model instead of org.wildfly.core:wildfly-cli.
alias_cli_shaded_package() {
  local cli_pom="${root}/cli/pom.xml"
  local common="${root}/core-feature-pack/galleon-common"
  if [ ! -f "${cli_pom}" ]; then
    echo "CLI POM is missing: ${cli_pom}"
    exit 1
  fi
  if [ -d "${common}" ]; then
    find "${common}" -name '*.xml' -not -path '*/target/*' -print0 |
      while IFS= read -r -d '' file; do
        if grep -q 'io\.github\.martinhickson\.wildfly-cli\.shaded' "$file"; then
          sed -i 's|io\.github\.martinhickson\.wildfly-cli\.shaded|org.wildfly.core.wildfly-cli.shaded|g' "$file"
        fi
      done
    if grep -R -n --include='*.xml' 'io\.github\.martinhickson\.wildfly-cli\.shaded' "${common}" | grep -v '/target/'; then
      echo "CLI shaded package name was not retargeted"
      exit 1
    fi
  fi
  if grep -q 'alias-published-cli-shaded-package' "${cli_pom}"; then
    echo "CLI shaded package is already renamed for the galleon plugin"
    return 0
  fi
  awk '
    /<goal>generate-shaded-descriptor<\/goal>/ { seen = 1 }
    seen && /^            <\/plugin>$/ && !done {
      print
      print "            <plugin>"
      print "                <groupId>org.apache.maven.plugins</groupId>"
      print "                <artifactId>maven-antrun-plugin</artifactId>"
      print "                <executions>"
      print "                    <execution>"
      print "                        <id>alias-published-cli-shaded-package</id>"
      print "                        <phase>package</phase>"
      print "                        <goals>"
      print "                            <goal>run</goal>"
      print "                        </goals>"
      print "                        <configuration>"
      print "                            <target>"
      print "                                <move file=\"${project.build.directory}/resources/packages/io.github.martinhickson.wildfly-cli.shaded\""
      print "                                      tofile=\"${project.build.directory}/resources/packages/org.wildfly.core.wildfly-cli.shaded\""
      print "                                      failonerror=\"true\"/>"
      print "                                <replace file=\"${project.build.directory}/resources/packages/org.wildfly.core.wildfly-cli.shaded/package.xml\""
      print "                                         token=\"io.github.martinhickson.wildfly-cli.shaded\""
      print "                                         value=\"org.wildfly.core.wildfly-cli.shaded\"/>"
      print "                            </target>"
      print "                        </configuration>"
      print "                    </execution>"
      print "                </executions>"
      print "            </plugin>"
      done = 1
      next
    }
    { print }
  ' "${cli_pom}" > "${cli_pom}.shaded"
  mv "${cli_pom}.shaded" "${cli_pom}"
  if ! grep -q 'alias-published-cli-shaded-package' "${cli_pom}"; then
    echo "CLI POM is missing the shaded package rename"
    exit 1
  fi
  echo "CLI shaded package will be renamed to org.wildfly.core.wildfly-cli.shaded"
}

alias_cli_shaded_package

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
