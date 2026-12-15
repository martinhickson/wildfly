#!/usr/bin/env bash
# Central rejects a property inside <artifactId>. Write the property value.
# A module that sets the same property to a different value, such as
# jipijapa-hibernate7, gets its own BOM import so the reactor build still
# selects that BOM after the parent text is a literal.
# Usage: write-central-artifact-ids.sh <module-list>
set -euo pipefail

modules="${1:?module list required}"

property_value() {
  local pom="$1"
  local prop="$2"
  awk -v prop="${prop}" '
    index($0, "<" prop ">") && index($0, "</" prop ">") {
      line = $0
      sub(".*<" prop ">", "", line)
      sub("</" prop ">.*", "", line)
      gsub(/^[ \t]+|[ \t]+$/, "", line)
      print line
      exit
    }
  ' "${pom}"
}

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
  props=$(grep -oE '<artifactId>\$\{[^}]+\}</artifactId>' "${pom}" | sed -E 's/.*\$\{([^}]+)\}.*/\1/' | sort -u || true)
  [ -n "${props}" ] || continue
  while IFS= read -r prop; do
    [ -n "${prop}" ] || continue
    value=$(property_value "${pom}" "${prop}")
    if [ -z "${value}" ] || [[ "${value}" == *'$'* ]] || [[ "${value}" == *'<'* ]]; then
      echo "Cannot resolve artifactId property ${prop} in ${pom}"
      exit 1
    fi
    # Coordinates of the dependency that used the property, copied onto modules
    # that select a different artifact with the same property.
    template=$(awk -v prop="${prop}" '
      /<dependency[ >]/ { in_dep = 1; block = "" }
      in_dep { block = block $0 "\n" }
      in_dep && /<\/dependency>/ {
        if (index(block, "<artifactId>${" prop "}</artifactId>")) {
          printf "%s", block
          exit
        }
        in_dep = 0
      }
    ' "${pom}")
    if [ -z "${template}" ]; then
      echo "No dependency carries artifactId property ${prop} in ${pom}"
      exit 1
    fi
    group=$(printf '%s\n' "${template}" | awk '/<groupId>/ { sub(/.*<groupId>/, ""); sub(/<\/groupId>.*/, ""); print; exit }')
    version=$(printf '%s\n' "${template}" | awk '/<version>/ { sub(/.*<version>/, ""); sub(/<\/version>.*/, ""); print; exit }')
    dtype=$(printf '%s\n' "${template}" | awk '/<type>/ { sub(/.*<type>/, ""); sub(/<\/type>.*/, ""); print; exit }')
    scope=$(printf '%s\n' "${template}" | awk '/<scope>/ { sub(/.*<scope>/, ""); sub(/<\/scope>.*/, ""); print; exit }')
    awk -v prop="${prop}" -v value="${value}" '
      {
        line = $0
        token = "<artifactId>${" prop "}</artifactId>"
        repl = "<artifactId>" value "</artifactId>"
        while ((at = index(line, token)) > 0) {
          line = substr(line, 1, at - 1) repl substr(line, at + length(token))
        }
        print line
      }
    ' "${pom}" > "${pom}.central-artifact"
    mv "${pom}.central-artifact" "${pom}"

    while IFS= read -r -d '' other; do
        [ "${other}" = "${pom}" ] && continue
        other_value=$(property_value "${other}" "${prop}")
        [ -n "${other_value}" ] || continue
        [ "${other_value}" = "${value}" ] && continue
        if [[ "${other_value}" == *'$'* ]] || [[ "${other_value}" == *'<'* ]]; then
          echo "Cannot use artifactId property value ${other_value} from ${other}"
          exit 1
        fi
        if grep -q "<artifactId>${other_value}</artifactId>" "${other}"; then
          continue
        fi
        awk -v group="${group}" -v artifact="${other_value}" -v version="${version}" -v dtype="${dtype}" -v scope="${scope}" '
          /<dependencyManagement[ >]/ { dm = 1 }
          dm && !inserted && /<dependencies[ >]/ {
            print
            indent = $0
            sub(/[^ \t].*/, "", indent)
            print indent "    <dependency>"
            print indent "        <groupId>" group "</groupId>"
            print indent "        <artifactId>" artifact "</artifactId>"
            print indent "        <version>" version "</version>"
            if (dtype != "") print indent "        <type>" dtype "</type>"
            if (scope != "") print indent "        <scope>" scope "</scope>"
            print indent "    </dependency>"
            inserted = 1
            next
          }
          /<\/dependencyManagement>/ { dm = 0 }
          { print }
          END {
            if (!inserted) exit 1
          }
        ' "${other}" > "${other}.central-artifact"
        mv "${other}.central-artifact" "${other}"
        echo "Added ${other_value} import to ${other} so it no longer depends on \${${prop}}"
    done < <(find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0)
  done <<< "${props}"
  if grep -q '<artifactId>${' "${pom}"; then
    echo "Published POM still has a property artifactId: ${pom}"
    exit 1
  fi
done < "${modules}"
echo "Published module POMs now use literal artifactIds"
