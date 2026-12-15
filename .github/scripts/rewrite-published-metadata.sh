#!/usr/bin/env bash
# Point the published POM at this fork. Does not commit.
# The reactor groupId rewrite is a separate script and must already have run.
# Usage: rewrite-published-metadata.sh <release-tag>
set -euo pipefail

TAG="${1:?release tag required}"

artifact_id() {
  awk '
    /<parent>/ { parent = 1 }
    /<\/parent>/ { parent = 0 }
    parent == 0 && /<artifactId>/ {
      line = $0
      sub(/.*<artifactId>/, "", line)
      sub(/<\/artifactId>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

root_artifact=$(artifact_id pom.xml)
case "${root_artifact}" in
  wildfly-parent)
    repo=wildfly
    product_name="WildFly fork"
    product_description="Fork of WildFly, published from github.com/martinhickson/wildfly."
    old_name="WildFly: Parent Aggregator"
    conn_prop=jboss.as.scm.connection
    url_prop=jboss.as.scm.url
    old_conn="git@github.com:wildfly/wildfly.git"
    old_url="https://github.com/wildfly/wildfly"
    add_distribution=1
    ;;
  wildfly-core-parent)
    repo=wildfly-core
    product_name="WildFly Core fork"
    product_description="Fork of WildFly Core, published from github.com/martinhickson/wildfly-core."
    old_name="WildFly: Core Parent Aggregator"
    conn_prop=wildfly.core.scm.connection
    url_prop=wildfly.core.scm.url
    old_conn="git@github.com:wildfly/wildfly-core.git"
    old_url="https://github.com/wildfly/wildfly-core"
    add_distribution=0
    ;;
  *)
    echo "Root artifact ${root_artifact} is not a WildFly or WildFly Core parent"
    exit 1
    ;;
esac

project_url="https://github.com/martinhickson/${repo}"
connection_value="https://github.com/martinhickson/${repo}.git"
license_url="https://www.apache.org/licenses/LICENSE-2.0.txt"

echo "Rewriting published identity for ${repo} tag ${TAG}"

find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    sed -i "s|http://repository.jboss.org/licenses/apache-2.0.txt|${license_url}|g" "${pom}"
  done

sed -i \
  -e "s|${old_conn}|${connection_value}|g" \
  -e "s|${old_url}|${project_url}|g" \
  -e "s|<name>${old_name}</name>|<name>${product_name}</name>|" \
  -e "s|<description>${old_name}</description>|<description>${product_description}</description>|" \
  pom.xml

awk -v tag="${TAG}" '
  /<scm>/ { scm = 1 }
  scm && /<tag>/ {
    sub(/<tag>.*<\/tag>/, "<tag>" tag "</tag>")
    tagged = 1
  }
  scm && /<\/scm>/ {
    if (!tagged) {
      match($0, /^[ \t]*/)
      print substr($0, 1, RLENGTH) "    <tag>" tag "</tag>"
    }
    scm = 0
  }
  { print }
' pom.xml > pom.xml.identity
mv pom.xml.identity pom.xml

if ! grep -q "<url>${project_url}</url>" pom.xml; then
  block_file=$(mktemp)
  cat > "${block_file}" <<EOF
    <url>${project_url}</url>

    <organization>
        <name>Martin Hickson</name>
        <url>https://github.com/martinhickson</url>
    </organization>

    <developers>
        <developer>
            <id>martinhickson</id>
            <name>Martin Hickson</name>
            <organization>Martin Hickson</organization>
            <organizationUrl>https://github.com/martinhickson</organizationUrl>
        </developer>
    </developers>

    <issueManagement>
        <system>GitHub</system>
        <url>${project_url}/issues</url>
    </issueManagement>

    <ciManagement>
        <system>GitHub Actions</system>
        <url>${project_url}/actions</url>
    </ciManagement>
EOF
  toplevel_distribution=$(awk '
    /<profiles>/ { exit }
    /<distributionManagement>/ { found = 1 }
    END { if (found) print "yes" }
  ' pom.xml)
  if [ "${add_distribution}" -eq 1 ] && [ -z "${toplevel_distribution}" ]; then
    cat >> "${block_file}" <<EOF

    <distributionManagement>
        <repository>
            <id>central</id>
            <url>https://central.sonatype.com/</url>
        </repository>
        <snapshotRepository>
            <id>central</id>
            <url>https://central.sonatype.com/repository/maven-snapshots/</url>
        </snapshotRepository>
    </distributionManagement>
EOF
  fi
  awk -v blockfile="${block_file}" '
    /<\/scm>/ && !done {
      print
      while ((getline line < blockfile) > 0) print line
      close(blockfile)
      done = 1
      next
    }
    { print }
  ' pom.xml > pom.xml.identity
  mv pom.xml.identity pom.xml
  rm -f "${block_file}"
fi

grep -q "<name>${product_name}</name>" pom.xml
grep -q "<tag>${TAG}</tag>" pom.xml
grep -q "<url>${project_url}</url>" pom.xml
grep -q "<${conn_prop}>${connection_value}</${conn_prop}>" pom.xml
grep -q "<${url_prop}>${project_url}</${url_prop}>" pom.xml
echo "Published identity now points at ${project_url} tag ${TAG}"
