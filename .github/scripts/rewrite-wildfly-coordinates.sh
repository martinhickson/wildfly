#!/usr/bin/env bash
# Rewrite reactor coordinates from org.wildfly to the published groupId.
# Channels stay org.wildfly.channels. Does not commit.
# Usage: rewrite-wildfly-coordinates.sh <reactor-artifact-id-file> [groupId]
set -euo pipefail

ids_file="${1:?reactor artifact id file required}"
release_group_id="${2:-io.github.martinhickson}"

if [ "${release_group_id}" = "org.wildfly" ]; then
  echo "GroupId already org.wildfly; leaving reactor coordinates"
  exit 0
fi

echo "Rewriting groupId org.wildfly -> ${release_group_id} for reactor modules only"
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
          sub(/<groupId>org\.wildfly<\/groupId>/, "<groupId>" release "</groupId>", lines[gid_line])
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
        if (gid_line == 0 && $0 ~ /<groupId>org\.wildfly<\/groupId>/) gid_line = n
        if (aid == "" && $0 ~ /<artifactId>/) aid = artifact_of($0)
        if (/<\/parent>/ || /<\/dependency>/) {
          flush_block()
          in_block = 0
        }
        next
      }
      {
        if ($0 ~ /<groupId>org\.wildfly<\/groupId>/) {
          pending = $0
          if (getline next_line != 1) {
            print pending
            next
          }
          if (next_line ~ /<artifactId>/ && reactor[artifact_of(next_line)]) {
            sub(/<groupId>org\.wildfly<\/groupId>/, "<groupId>" release "</groupId>", pending)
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

find . -type f \( -name '*.xml' -o -name '*.yaml' -o -name '*.yml' -o -name '*.properties' \) \
  -not -path './.git/*' -not -path './.github/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' file; do
    if grep -q 'org\.wildfly:' "$file"; then
      awk -v ids="${ids_file}" -v release="${release_group_id}" '
        BEGIN {
          while ((getline id < ids) > 0) reactor[id] = 1
          close(ids)
        }
        {
          line = $0
          out = ""
          while (match(line, /org\.wildfly:[A-Za-z0-9._-]+/)) {
            token = substr(line, RSTART, RLENGTH)
            art = substr(token, 13)
            repl = (reactor[art] ? release ":" art : token)
            out = out substr(line, 1, RSTART - 1) repl
            line = substr(line, RSTART + RLENGTH)
          }
          line = out line
          if (line ~ /group-id="org\.wildfly"/ && match(line, /artifact-id="[A-Za-z0-9._-]+"/)) {
            art = substr(line, RSTART + 13, RLENGTH - 14)
            if (reactor[art]) {
              sub(/group-id="org\.wildfly"/, "group-id=\"" release "\"", line)
            }
          }
          print line
        }
      ' "$file" > "$file.release"
      mv "$file.release" "$file"
    fi
    if grep -q 'org\.wildfly\.wildfly-client-all\.shaded' "$file"; then
      sed -i "s|org\\.wildfly\\.wildfly-client-all\\.shaded|${release_group_id}.wildfly-client-all.shaded|g" "$file"
    fi
  done

# channels.maven.groupId is ${project.groupId}.channels. The channel modules
# keep the literal groupId org.wildfly.channels, so the property must too.
find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    if grep -q '<channels.maven.groupId>${project.groupId}.channels</channels.maven.groupId>' "${pom}"; then
      sed -i 's|<channels.maven.groupId>\${project.groupId}.channels</channels.maven.groupId>|<channels.maven.groupId>org.wildfly.channels</channels.maven.groupId>|' "${pom}"
    fi
  done
