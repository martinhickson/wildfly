#!/usr/bin/env bash
# Point WildFly at the Core groupId that was published. The Core tag stays
# io.github.martinhickson. Java packages under org.wildfly.core stay.
# The version property version.org.wildfly.core stays.
# Usage: rewrite-published-core-coordinates.sh <core-artifact-id-file> [groupId]
set -euo pipefail

ids_file="${1:?core artifact id file required}"
release_group_id="${2:-io.github.martinhickson}"

if [ ! -s "${ids_file}" ]; then
  echo "Core artifact id file is empty: ${ids_file}"
  exit 1
fi

echo "Rewriting Core coordinates org.wildfly.core -> ${release_group_id}"

find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    awk -v ids="${ids_file}" -v release="${release_group_id}" '
      BEGIN {
        while ((getline id < ids) > 0) reactor[id] = 1
        close(ids)
      }
      function artifact_of(line,   value) {
        value = line
        sub(/.*<artifactId>/, "", value)
        sub(/<\/artifactId>.*/, "", value)
        gsub(/[ \t]/, "", value)
        return value
      }
      function flush_block() {
        if (gid_line > 0 && aid != "" && reactor[aid]) {
          sub(/<groupId>org\.wildfly\.core<\/groupId>/, "<groupId>" release "</groupId>", lines[gid_line])
        }
        for (i = 1; i <= n; i++) print lines[i]
        n = 0
        gid_line = 0
        aid = ""
      }
      /<parent>/ || /<dependency>/ {
        in_block = 1
      }
      in_block {
        lines[++n] = $0
        if (gid_line == 0 && $0 ~ /<groupId>org\.wildfly\.core<\/groupId>/) gid_line = n
        if (aid == "" && $0 ~ /<artifactId>/) aid = artifact_of($0)
        if (/<\/parent>/ || /<\/dependency>/) {
          flush_block()
          in_block = 0
        }
        next
      }
      {
        if ($0 ~ /<groupId>org\.wildfly\.core<\/groupId>/) {
          pending = $0
          if (getline next_line != 1) {
            print pending
            next
          }
          if (next_line ~ /<artifactId>/ && reactor[artifact_of(next_line)]) {
            sub(/<groupId>org\.wildfly\.core<\/groupId>/, "<groupId>" release "</groupId>", pending)
          }
          print pending
          print next_line
          next
        }
        print
      }
    ' "${pom}" > "${pom}.release"
    mv "${pom}.release" "${pom}"
  done

# org.wildfly.core: is 17 characters. A comment names event-logger; the
# published artifact is wildfly-event-logger.
files=$(mktemp)
find . -type f \( -name '*.xml' -o -name '*.yaml' -o -name '*.yml' -o -name '*.properties' -o -name '*.java' -o -name '*.adoc' \) \
  -not -path './.git/*' -not -path '*/target/*' -print0 > "${files}"

token_files=$(mktemp)
xargs -0 grep -l -F 'org.wildfly.core:' < "${files}" > "${token_files}" || true
while IFS= read -r file; do
  [ -n "${file}" ] || continue
  awk -v ids="${ids_file}" -v release="${release_group_id}" '
    BEGIN {
      while ((getline id < ids) > 0) reactor[id] = 1
      close(ids)
    }
    {
      line = $0
      out = ""
      while (match(line, /org\.wildfly\.core:[A-Za-z0-9.-]+/)) {
        token = substr(line, RSTART, RLENGTH)
        art = substr(token, 18)
        if (art == "event-logger" && reactor["wildfly-event-logger"]) {
          art = "wildfly-event-logger"
        }
        repl = (reactor[art] ? release ":" art : token)
        out = out substr(line, 1, RSTART - 1) repl
        line = substr(line, RSTART + RLENGTH)
      }
      print out line
    }
  ' "$file" > "$file.release"
  mv "$file.release" "$file"
done < "${token_files}"

group_files=$(mktemp)
xargs -0 grep -l -F 'name="org.wildfly.core"' < "${files}" > "${group_files}" || true
while IFS= read -r file; do
  [ -n "${file}" ] || continue
  sed -i "s|name=\"org\\.wildfly\\.core\"|name=\"${release_group_id}\"|g" "$file"
done < "${group_files}"

# WfInstallPlugin looks up the package org.wildfly.core.wildfly-cli.shaded by that
# literal name when it builds the embedded CLI classpath. Leave that name alone.
shaded_files=$(mktemp)
xargs -0 grep -l -F 'org.wildfly.core.wildfly-elytron-tool-wrapper.shaded' < "${files}" > "${shaded_files}" || true
while IFS= read -r file; do
  [ -n "${file}" ] || continue
  sed -i \
    -e "s|org\\.wildfly\\.core\\.wildfly-elytron-tool-wrapper\\.shaded|${release_group_id}.wildfly-elytron-tool-wrapper.shaded|g" \
    "$file"
done < "${shaded_files}"

rm -f "${files}" "${token_files}" "${group_files}" "${shaded_files}"
