#!/usr/bin/env bash
# Central does not inherit description, URL, license, SCM, or developers.
# Write them into every published module POM. Does not commit.
# Usage: write-central-module-metadata.sh <release-tag> <module-list>
set -euo pipefail

tag="${1:?release tag required}"
modules="${2:?module list required}"
project_url="https://github.com/martinhickson/wildfly"
license_url="https://www.apache.org/licenses/LICENSE-2.0.txt"

while IFS= read -r module; do
  [ -n "${module}" ] || continue
  if [ "${module}" = "." ]; then
    pom="pom.xml"
  else
    pom="${module}/pom.xml"
  fi
  if [ ! -f "${pom}" ]; then
    echo "Published module has no POM: ${module}"
    exit 1
  fi
  awk -v tag="${tag}" -v project_url="${project_url}" -v license_url="${license_url}" '
    function xml_escape(text) {
      gsub(/&/, "\\&amp;", text)
      gsub(/</, "\\&lt;", text)
      gsub(/>/, "\\&gt;", text)
      return text
    }
    {
      lines[++n] = $0
    }
    END {
      header = 1
      in_parent = 0
      for (i = 1; i <= n; i++) {
        line = lines[i]
        if (line ~ /<parent[ >]/) in_parent = 1
        if (line ~ /<\/parent>/) in_parent = 0
        if (header && line ~ /<(dependencies|dependencyManagement|build|profiles)[ >]/) header = 0
        if (!header) continue
        if (line ~ /<description[ >]/) has_desc = 1
        if (line ~ /<url[ >]/) has_url = 1
        if (line ~ /<licenses[ >]/) has_lic = 1
        if (line ~ /<scm[ >]/) has_scm = 1
        if (line ~ /<developers[ >]/) has_dev = 1
        if (!in_parent && name == "" && line ~ /<name[ >]/ && line ~ /<\/name>/) {
          name = line
          sub(/.*<name>/, "", name)
          sub(/<\/name>.*/, "", name)
          gsub(/^[ \t]+|[ \t]+$/, "", name)
        }
        if (line ~ /<\/name>/) name_at = i
        if (line ~ /<\/description>/) desc_at = i
        if (!in_parent && artifact_at == 0 && line ~ /<artifactId[ >]/) artifact_at = i
      }
      if (has_desc && has_url && has_lic && has_scm && has_dev) {
        for (i = 1; i <= n; i++) print lines[i]
        exit 0
      }
      insert_at = name_at
      if (desc_at > insert_at) insert_at = desc_at
      if (insert_at == 0) insert_at = artifact_at
      if (insert_at == 0) {
        print "No insertion point in " FILENAME > "/dev/stderr"
        exit 1
      }
      indent = lines[insert_at]
      sub(/[^ \t].*/, "", indent)
      if (!has_desc) {
        desc = name != "" ? name : "Fork of WildFly, published from github.com/martinhickson/wildfly."
        block[++b] = indent "<description>" xml_escape(desc) "</description>"
      }
      if (!has_url) block[++b] = indent "<url>" project_url "</url>"
      if (!has_lic) {
        block[++b] = indent "<licenses>"
        block[++b] = indent "    <license>"
        block[++b] = indent "        <name>Apache License 2.0</name>"
        block[++b] = indent "        <url>" license_url "</url>"
        block[++b] = indent "        <distribution>repo</distribution>"
        block[++b] = indent "    </license>"
        block[++b] = indent "</licenses>"
      }
      if (!has_scm) {
        block[++b] = indent "<scm>"
        block[++b] = indent "    <connection>scm:git:" project_url ".git</connection>"
        block[++b] = indent "    <developerConnection>scm:git:" project_url ".git</developerConnection>"
        block[++b] = indent "    <url>" project_url "</url>"
        block[++b] = indent "    <tag>" tag "</tag>"
        block[++b] = indent "</scm>"
      }
      if (!has_dev) {
        block[++b] = indent "<developers>"
        block[++b] = indent "    <developer>"
        block[++b] = indent "        <id>martinhickson</id>"
        block[++b] = indent "        <name>Martin Hickson</name>"
        block[++b] = indent "        <organization>Martin Hickson</organization>"
        block[++b] = indent "        <organizationUrl>https://github.com/martinhickson</organizationUrl>"
        block[++b] = indent "    </developer>"
        block[++b] = indent "</developers>"
      }
      for (i = 1; i <= insert_at; i++) print lines[i]
      for (i = 1; i <= b; i++) print block[i]
      for (i = insert_at + 1; i <= n; i++) print lines[i]
    }
  ' "${pom}" > "${pom}.central-metadata"
  mv "${pom}.central-metadata" "${pom}"
  for needle in "<description>" "<licenses>" "<scm>" "<developers>" "${project_url}</url>" "<tag>${tag}</tag>"; do
    if ! grep -q "${needle}" "${pom}"; then
      echo "Published POM is missing ${needle}: ${pom}"
      exit 1
    fi
  done
done < "${modules}"
echo "Published module POMs now include description, URL, license, SCM, and developers"
