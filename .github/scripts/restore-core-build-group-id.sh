#!/usr/bin/env bash
# A Core release commit publishes io.github.martinhickson. WildFly still
# resolves org.wildfly.core while it builds. Restore that build coordinate
# in a temporary Core checkout. Does not commit.
# Usage: restore-core-build-group-id.sh <core-tree>
set -euo pipefail

root="${1:?core tree required}"
cd "${root}"

project_group_id() {
  awk '
    /<parent>/ { parent = 1 }
    /<\/parent>/ { parent = 0; header = 1; next }
    header && /<(dependencies|dependencyManagement|build|profiles|modules|reporting|repositories)>/ { exit }
    header && /<groupId>/ {
      line = $0
      sub(/.*<groupId>/, "", line)
      sub(/<\/groupId>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

published=$(project_group_id pom.xml)
if [ "${published}" != "io.github.martinhickson" ]; then
  echo "Core groupId is ${published:-missing}; build coordinates already match"
  exit 0
fi

ids_file=$(mktemp)
find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    awk '
      /<parent>/ { parent = 1 }
      /<\/parent>/ { parent = 0; next }
      parent == 0 && /<artifactId>/ {
        line = $0
        sub(/.*<artifactId>/, "", line)
        sub(/<\/artifactId>.*/, "", line)
        gsub(/[ \t]/, "", line)
        print line
        exit
      }
    ' "${pom}"
  done | sort -u > "${ids_file}"

echo "Restoring org.wildfly.core build coordinates for the WildFly reactor"
find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    awk -v ids="${ids_file}" '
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
          sub(/<groupId>io\.github\.martinhickson<\/groupId>/, "<groupId>org.wildfly.core</groupId>", lines[gid_line])
        }
        for (i = 1; i <= n; i++) print lines[i]
        n = 0
        gid_line = 0
        aid = ""
      }
      /<parent>/ || /<dependency>/ || /<dependencyManagement>/ {
        in_block = 1
      }
      in_block {
        lines[++n] = $0
        if (gid_line == 0 && $0 ~ /<groupId>io\.github\.martinhickson<\/groupId>/) gid_line = n
        if (aid == "" && $0 ~ /<artifactId>/) aid = artifact_of($0)
        if (/<\/parent>/ || /<\/dependency>/ || /<\/dependencyManagement>/) {
          flush_block()
          in_block = 0
        }
        next
      }
      {
        if ($0 ~ /<groupId>io\.github\.martinhickson<\/groupId>/) {
          pending = $0
          if (getline next_line != 1) {
            print pending
            next
          }
          if (next_line ~ /<artifactId>/ && reactor[artifact_of(next_line)]) {
            sub(/<groupId>io\.github\.martinhickson<\/groupId>/, "<groupId>org.wildfly.core</groupId>", pending)
          }
          print pending
          print next_line
          next
        }
        print
      }
    ' "${pom}" > "${pom}.build"
    mv "${pom}.build" "${pom}"
  done

find . -type f \( -name '*.xml' -o -name '*.yaml' -o -name '*.yml' -o -name '*.properties' \) \
  -not -path './.git/*' -not -path './.github/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' file; do
    if grep -q 'io\.github\.martinhickson:' "$file"; then
      awk -v ids="${ids_file}" '
        BEGIN {
          while ((getline id < ids) > 0) reactor[id] = 1
          close(ids)
        }
        {
          line = $0
          out = ""
          while (match(line, /io\.github\.martinhickson:[A-Za-z0-9._-]+/)) {
            token = substr(line, RSTART, RLENGTH)
            art = substr(token, 25)
            repl = (reactor[art] ? "org.wildfly.core:" art : token)
            out = out substr(line, 1, RSTART - 1) repl
            line = substr(line, RSTART + RLENGTH)
          }
          print out line
        }
      ' "$file" > "$file.build"
      mv "$file.build" "$file"
    fi
    if grep -q 'io\.github\.martinhickson\.wildfly-.*\.shaded' "$file"; then
      sed -i \
        -e 's|io\.github\.martinhickson\.wildfly-cli\.shaded|org.wildfly.core.wildfly-cli.shaded|g' \
        -e 's|io\.github\.martinhickson\.wildfly-elytron-tool-wrapper\.shaded|org.wildfly.core.wildfly-elytron-tool-wrapper.shaded|g' \
        "$file"
    fi
  done
rm -f "${ids_file}"

restored=$(project_group_id pom.xml)
if [ "${restored}" != "org.wildfly.core" ]; then
  echo "Core build groupId is ${restored}, expected org.wildfly.core"
  exit 1
fi
echo "Core build groupId is org.wildfly.core"
