#!/usr/bin/env bash
# Manual release of the tag that GitHub already published.
# The modules on that tag already carry RELEASE_VERSION. The root pom was left
# at 36.0.1.Final, so only that one version is updated.
set -euo pipefail

if [ -z "${JFA_USER:-}" ] || [ -z "${JFA_PASS:-}" ]; then
  echo "JFA_USER and JFA_PASS are required. They are the Artifactory group variables."
  exit 1
fi
if [ -z "${RELEASE_VERSION:-}" ]; then
  echo "RELEASE_VERSION is required. Set it when you run the pipeline."
  exit 1
fi

project_version() {
  awk '
    /<parent>/ { parent = 1 }
    /<\/parent>/ { parent = 0 }
    parent == 0 && /<version>/ {
      line = $0
      sub(/.*<version>/, "", line)
      sub(/<\/version>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

parent_version() {
  awk '
    /<parent>/ { parent = 1; next }
    /<\/parent>/ { exit }
    parent == 1 && /<version>/ {
      line = $0
      sub(/.*<version>/, "", line)
      sub(/<\/version>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

project_artifact_id() {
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

header_version() {
  awk '
    /<parent>/ { parent = 1 }
    /<\/parent>/ { parent = 0; header = 1; next }
    header && /<(dependencies|dependencyManagement|build|profiles|modules|reporting|repositories)>/ { exit }
    header && /<version>/ {
      line = $0
      sub(/.*<version>/, "", line)
      sub(/<\/version>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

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

parent_group_id() {
  awk '
    /<parent>/ { parent = 1; next }
    /<\/parent>/ { exit }
    parent == 1 && /<groupId>/ {
      line = $0
      sub(/.*<groupId>/, "", line)
      sub(/<\/groupId>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "$1"
}

echo "Release version ${RELEASE_VERSION}"
module_version=$(parent_version ee/pom.xml)
if [ "${module_version}" != "${RELEASE_VERSION}" ]; then
  echo "The tag modules are ${module_version}, and RELEASE_VERSION is ${RELEASE_VERSION}"
  exit 1
fi
root_version=$(project_version pom.xml)
if [ "${root_version}" != "${RELEASE_VERSION}" ]; then
  echo "Root pom is ${root_version}. Updating that version only."
  awk -v newv="${RELEASE_VERSION}" '
    /<parent>/ { parent = 1 }
    /<\/parent>/ { parent = 0 }
    parent == 0 && !done && /<version>/ {
      sub(/<version>[^<]*<\/version>/, "<version>" newv "</version>")
      done = 1
    }
    { print }
  ' pom.xml > pom.xml.release
  mv pom.xml.release pom.xml
fi

settings=$(mktemp)
chmod 600 "${settings}"
trap 'rm -f "${settings}"' EXIT
bash .gitlab/write-settings.sh "${settings}"
bash .gitlab/prepare-build.sh "${settings}"

echo "Install the release before rewriting the groupId"
install_log=$(mktemp)
set +e
mvn -U -B -s "${settings}" -Dmaven.repo.local="$(pwd)/.m2" \
  -Dorg.slf4j.simpleLogger.log.org.apache.maven.cli.transfer.Slf4jMavenTransferListener=warn \
  -Dmaven.compiler.showWarnings=false -Dmaven.compiler.showDeprecation=false \
  -Dgalleon.fork.embedded=false \
  -Dquickly install -Drelease=true -DskipTests=true -Denforcer.skip=true -Dcheckstyle.skip=true \
  >"${install_log}" 2>&1
status=$?
set -e
if [ "${status}" -ne 0 ]; then
  echo "Install failed"
  tail -n 100 "${install_log}"
  exit "${status}"
fi

declare -A id_to_pom
while IFS= read -r pom_path; do
  module_id=$(project_artifact_id "${pom_path}")
  [ -n "${module_id}" ] || continue
  id_to_pom["${module_id}"]="${pom_path#./}"
done < <(find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -not -path '/tmp/*')

pom_paths=()
artifact_ids=()
declare -A seen_id
while read -r module_id; do
  [ -n "${id_to_pom[${module_id}]:-}" ] || continue
  [ -n "${seen_id[${module_id}]:-}" ] && continue
  seen_id["${module_id}"]=1
  pom_paths+=("${id_to_pom[${module_id}]}")
  artifact_ids+=("${module_id}")
done < <(grep -oE ' @ [A-Za-z0-9._-]+ ---' "${install_log}" | sed -E 's/^ @ //; s/ ---$//')
rm -f "${install_log}"
if [ "${#artifact_ids[@]}" -eq 0 ]; then
  echo "The install log did not list the reactor modules"
  exit 1
fi
echo "Reactor modules: ${#artifact_ids[@]}"

release_group_id=io.github.martinhickson
echo "Rewriting groupId org.wildfly -> ${release_group_id} for reactor modules only"
ids_file=$(mktemp)
printf '%s\n' "${artifact_ids[@]}" > "${ids_file}"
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
rm -f "${ids_file}"

# channels.maven.groupId is ${project.groupId}.channels. The channel modules
# keep the literal groupId org.wildfly.channels, so the property must too.
find . -name pom.xml -not -path './.git/*' -not -path '*/target/*' -print0 |
  while IFS= read -r -d '' pom; do
    if grep -q '<channels.maven.groupId>${project.groupId}.channels</channels.maven.groupId>' "${pom}"; then
      sed -i 's|<channels.maven.groupId>\${project.groupId}.channels</channels.maven.groupId>|<channels.maven.groupId>org.wildfly.channels</channels.maven.groupId>|' "${pom}"
    fi
  done

echo "Copy installed reactor artifacts to ${release_group_id} in the local repo"
mirror_root="$(pwd)/.m2/io/github/martinhickson"
mkdir -p "${mirror_root}"
copied=0
for module_id in "${artifact_ids[@]}"; do
  src="$(pwd)/.m2/org/wildfly/${module_id}"
  if [ -d "${src}" ]; then
    rm -rf "${mirror_root}/${module_id}"
    cp -a "${src}" "${mirror_root}/${module_id}"
    copied=$((copied + 1))
  fi
done
echo "Copied ${copied} reactor artifacts into the local repo"
if [ "${copied}" -eq 0 ]; then
  echo "The install did not leave reactor artifacts under .m2/org/wildfly"
  exit 1
fi

echo "Skip server verification on deploy. The install already verified it."
awk '
  /<artifactId>maven-verifier-plugin<\/artifactId>/ { verifier = 1 }
  verifier && /<phase>verify<\/phase>/ {
    sub("<phase>verify</phase>", "<phase>none</phase>")
    verifier = 0
  }
  { print }
' pom.xml > pom.xml.release
mv pom.xml.release pom.xml

repo="central::default::https://repoaws.bravurasolutions.net/artifactory/ext-release-local"
echo "deploy repository id=central url=https://repoaws.bravurasolutions.net/artifactory/ext-release-local"
grep -m1 '<groupId>' pom.xml

resume=()
artifactory="https://repoaws.bravurasolutions.net/artifactory/ext-release-local"
published=0
for module_id in "${artifact_ids[@]}"; do
  pom="${id_to_pom[${module_id}]}"
  gid=$(project_group_id "${pom}")
  if [ -z "${gid}" ] || [[ "${gid}" == *'$'* ]]; then
    gid=$(parent_group_id "${pom}")
  fi
  if [ -z "${gid}" ] || [[ "${gid}" == *'$'* ]]; then
    gid="${release_group_id}"
  fi
  ver=$(header_version "${pom}")
  if [ -z "${ver}" ] || [[ "${ver}" == *'$'* ]]; then
    ver=$(parent_version "${pom}")
  fi
  if [ -z "${ver}" ] || [[ "${ver}" == *'$'* ]]; then
    ver="${RELEASE_VERSION}"
  fi
  rel_path="$(printf '%s' "${gid}" | tr '.' '/')/${module_id}/${ver}/${module_id}-${ver}.pom"
  code=$(curl -sS -o /dev/null -w '%{http_code}' --user "${JFA_USER}:${JFA_PASS}" --head "${artifactory}/${rel_path}")
  case "${code}" in
    200)
      published=$((published + 1))
      ;;
    401|403)
      echo "Artifactory rejected the deploy user while checking ${gid}:${module_id}"
      exit 1
      ;;
    *)
      echo "First module not in Artifactory: ${gid}:${module_id}:${ver} (${code}). ${published} already published."
      resume=(-rf ":${module_id}")
      break
      ;;
  esac
done
if [ -z "${resume[*]:-}" ]; then
  echo "Every reactor module is already in Artifactory (${published})"
  exit 0
fi

while true; do
  log=$(mktemp)
  echo "---- deploy ${resume[*]:-reactor} to ${repo} ----"
  set +e
  mvn -B -e -s "${settings}" -Dmaven.repo.local="$(pwd)/.m2" \
    deploy -Dquickly -Drelease=true -DskipTests=true -DnoCompile -Denforcer.skip=true -Dcheckstyle.skip=true \
    -Dgalleon.skip=true -Dwildfly.provision.skip=true \
    "${resume[@]}" \
    -DaltDeploymentRepository="${repo}" \
    -DretryFailedDeploymentCount=10 >"${log}" 2>&1
  status=$?
  set -e
  grep -E 'Uploading to central:|Uploaded to central:|\[ERROR\]|BUILD FAILURE|BUILD SUCCESS|HTTP Status:' "${log}" || true
  if [ "${status}" -eq 0 ]; then
    rm -f "${log}"
    break
  fi
  if ! grep -q 'HTTP Status: 409' "${log}"; then
    echo "Deploy failed"
    tail -n 120 "${log}"
    rm -f "${log}"
    exit "${status}"
  fi
  failed=$(sed -n 's/.* on project \([^ :]*\):.*/\1/p' "${log}" | head -1)
  rm -f "${log}"
  if [ -z "${failed}" ]; then
    echo "Deploy failed with 409 and the module name was not in the log"
    exit "${status}"
  fi
  echo "Already published: ${failed}"
  next=""
  found=0
  for i in "${!artifact_ids[@]}"; do
    if [ "${found}" -eq 1 ]; then
      next="${artifact_ids[$i]}"
      break
    fi
    if [ "${artifact_ids[$i]}" = "${failed}" ]; then
      found=1
    fi
  done
  if [ -z "${next}" ]; then
    echo "No further modules after ${failed}"
    break
  fi
  if [ "${resume[*]:-}" = "-rf :${next}" ]; then
    echo "Deploy did not advance past ${failed}"
    exit 1
  fi
  resume=(-rf ":${next}")
done
