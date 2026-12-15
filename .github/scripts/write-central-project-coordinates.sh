#!/usr/bin/env bash
# Central reads each POM file on its own. groupId and version on the parent
# element are not the project's coordinates. Write them on the project and
# leave the parent in place so the reactor still inherits the build.
# Usage: write-central-project-coordinates.sh <release-tag> <module-list> [groupId]
set -euo pipefail

tag="${1:?release tag required}"
modules="${2:?module list required}"
release_group="${3:-io.github.martinhickson}"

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
  awk -v tag="${tag}" -v release="${release_group}" '
    {
      lines[++n] = $0
    }
    END {
      in_parent = 0
      header = 1
      for (i = 1; i <= n; i++) {
        line = lines[i]
        if (line ~ /<parent[ >]/) in_parent = 1
        if (in_parent && line ~ /<\/parent>/) {
          in_parent = 0
          parent_at = i
          continue
        }
        if (header && line ~ /<(dependencies|dependencyManagement|build|profiles|modules)[ >]/) header = 0
        if (!header || in_parent) continue
        if (line ~ /<groupId[ >]/) has_g = 1
        if (line ~ /<version[ >]/) has_v = 1
        if (line ~ /<modelVersion[ >]/) model_at = i
      }
      if (has_g && has_v) {
        for (i = 1; i <= n; i++) print lines[i]
        exit 0
      }
      at = parent_at > 0 ? parent_at : model_at
      if (at == 0) {
        print "No coordinate insertion point" > "/dev/stderr"
        exit 1
      }
      indent = lines[at]
      sub(/[^ \t].*/, "", indent)
      for (i = 1; i <= at; i++) print lines[i]
      if (!has_g) print indent "<groupId>" release "</groupId>"
      if (!has_v) print indent "<version>" tag "</version>"
      for (i = at + 1; i <= n; i++) print lines[i]
    }
  ' "${pom}" > "${pom}.central-coordinates"
  mv "${pom}.central-coordinates" "${pom}"
  if ! awk -v tag="${tag}" -v release="${release_group}" '
    /<parent[ >]/ { in_parent = 1 }
    /<\/parent>/ { in_parent = 0; next }
    in_parent { next }
    /<(dependencies|dependencyManagement|build|profiles|modules)[ >]/ { exit }
    index($0, "<groupId>" release "</groupId>") { has_g = 1 }
    index($0, "<version>" tag "</version>") { has_v = 1 }
    END { exit !(has_g && has_v) }
  ' "${pom}"; then
    echo "Published POM is missing its own groupId or version: ${pom}"
    exit 1
  fi
done < "${modules}"
echo "Published module POMs now include their own groupId and version"
