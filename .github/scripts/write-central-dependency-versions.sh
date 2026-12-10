#!/usr/bin/env bash
# Central does not inherit a dependency version from dependencyManagement.
# Copy the resolved version from the effective POM into each published POM.
# The effective POM is the single file written by help:effective-pom for the reactor.
# Usage: write-central-dependency-versions.sh <module-list> <effective-pom>
set -euo pipefail

modules="${1:?module list required}"
effective="${2:?effective pom required}"
if [ ! -s "${effective}" ]; then
  echo "Effective POM is missing: ${effective}"
  exit 1
fi

map_file=$(mktemp)
awk '
  function xmltext(line, tag,    text) {
    text = line
    if (text !~ "<" tag ">.*</" tag ">") return ""
    sub(".*<" tag ">", "", text)
    sub("</" tag ">.*", "", text)
    gsub(/^[ \t]+|[ \t]+$/, "", text)
    return text
  }
  /<projects[ >]/ { in_projects = 1 }
  /<project[ >]/ { project_depth++ }
  /<\/project>/ {
    if (project_depth == 1) {
      owner = ""
      in_dep = 0
      in_excl = 0
    }
    if (project_depth > 0) project_depth--
  }
  /<parent[ >]/ { parent_depth++ }
  /<\/parent>/ { if (parent_depth > 0) parent_depth-- }
  /<plugin[ >]/ { plugin++ }
  /<\/plugin>/ { if (plugin > 0) plugin-- }
  /<exclusion[ >]/ { if (in_dep) in_excl = 1 }
  /<\/exclusion>/ { in_excl = 0 }
  /<dependency[ >]/ {
    if (project_depth == 1 && plugin == 0 && parent_depth == 0) {
      in_dep = 1
      in_excl = 0
      g = ""
      a = ""
      v = ""
      t = ""
      c = ""
    }
  }
  /<\/dependency>/ {
    if (in_dep && !in_excl && g != "" && a != "" && v != "") {
      if (t == "") t = "jar"
      print owner "\t" g "\t" a "\t" t "\t" c "\t" v
    }
    in_dep = 0
    in_excl = 0
  }
  {
    if (project_depth != 1 || plugin != 0) next
    text = xmltext($0, "artifactId")
    # A one-line <parent>...<artifactId> closes before this rule runs.
    if (owner == "" && !in_dep && parent_depth == 0 && $0 !~ /<parent[ >]/ && text != "") owner = text
    if (parent_depth != 0 || !in_dep || in_excl) next
    if (g == "") g = xmltext($0, "groupId")
    if (a == "") a = xmltext($0, "artifactId")
    if (v == "") v = xmltext($0, "version")
    if (t == "") t = xmltext($0, "type")
    if (c == "") c = xmltext($0, "classifier")
  }
' "${effective}" > "${map_file}"

if [ ! -s "${map_file}" ]; then
  echo "Effective POM has no dependency versions: ${effective}"
  exit 1
fi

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
  awk -v mapfile="${map_file}" -v pompath="${pom}" '
    function xmltext(line, tag,    text) {
      text = line
      if (text !~ "<" tag ">.*</" tag ">") return ""
      sub(".*<" tag ">", "", text)
      sub("</" tag ">.*", "", text)
      gsub(/^[ \t]+|[ \t]+$/, "", text)
      return text
    }
    BEGIN {
      while ((getline line < mapfile) > 0) {
        nfields = split(line, field, "\t")
        if (nfields >= 6) {
          versions[field[1] "\t" field[2] "\t" field[3] "\t" field[4] "\t" field[5]] = field[6]
        }
      }
      close(mapfile)
    }
    function flush_dep(    key, version, i, indent, out) {
      if (!in_dep) return
      if (!has_version && g != "" && a != "") {
        if (t == "") t = "jar"
        key = owner "\t" g "\t" a "\t" t "\t" c
        version = versions[key]
        if (version == "") {
          print "No resolved version for " g ":" a " in " pompath > "/dev/stderr"
          exit 1
        }
        for (i = 1; i <= dep_n; i++) {
          print dep[i]
          if (!inserted && dep[i] ~ /<\/artifactId>/) {
            indent = dep[i]
            sub(/[^ \t].*/, "", indent)
            print indent "<version>" version "</version>"
            inserted = 1
          }
        }
        if (!inserted) {
          print "No artifactId for " g ":" a " in " pompath > "/dev/stderr"
          exit 1
        }
      } else {
        for (i = 1; i <= dep_n; i++) print dep[i]
      }
      in_dep = 0
      in_excl = 0
      has_version = 0
      inserted = 0
      dep_n = 0
      g = ""
      a = ""
      t = ""
      c = ""
    }
    /<parent[ >]/ { parent_depth++ }
    /<\/parent>/ { if (parent_depth > 0) parent_depth-- }
    /<plugin[ >]/ { plugin++ }
    /<\/plugin>/ { if (plugin > 0) plugin-- }
    !in_dep && !parent_depth && !plugin && owner == "" && /<artifactId[ >]/ {
      text = xmltext($0, "artifactId")
      if (text != "") owner = text
    }
    plugin > 0 {
      print
      next
    }
    /<exclusion[ >]/ { if (in_dep) in_excl = 1 }
    /<\/exclusion>/ { in_excl = 0 }
    /<dependency[ >]/ && !in_dep {
      in_dep = 1
      in_excl = 0
      has_version = 0
      inserted = 0
      dep_n = 0
      g = ""
      a = ""
      t = ""
      c = ""
    }
    in_dep {
      dep[++dep_n] = $0
      if (!in_excl && /<version[ >]/) has_version = 1
      if (!in_excl && g == "") g = xmltext($0, "groupId")
      if (!in_excl && a == "") a = xmltext($0, "artifactId")
      if (!in_excl && t == "") t = xmltext($0, "type")
      if (!in_excl && c == "") c = xmltext($0, "classifier")
      if (/<\/dependency>/) flush_dep()
      next
    }
    { print }
  ' "${pom}" > "${pom}.central-versions"
  mv "${pom}.central-versions" "${pom}"
done < "${modules}"
rm -f "${map_file}"
echo "Published module POMs now include dependency versions"
