#!/usr/bin/env bash
# Jar modules with no Java sources do not get a javadoc jar. Central requires
# one when the published jar contains classes. A shaded jar such as
# wildfly-client-all is in that set. The placeholder is not on the compile
# source path, so the main jar stays unchanged.
# Modules that also publish no sources jar get a sources jar the same way.
# Usage: write-central-javadoc-sources.sh <module-list>
set -euo pipefail

modules="${1:?module list required}"

placeholder_java() {
  local file="$1"
  mkdir -p "$(dirname "${file}")"
  cat > "${file}" <<'EOF'
package org.wildfly.central;

/**
 * This published module has no Java sources of its own.
 */
public final class CentralPublishedModule {
    private CentralPublishedModule() {
    }
}
EOF
}

javadoc_plugin='            <plugin>
                <groupId>org.apache.maven.plugins</groupId>
                <artifactId>maven-javadoc-plugin</artifactId>
                <version>3.11.2</version>
                <configuration>
                    <sourcepath>${project.basedir}/src/central-javadoc</sourcepath>
                    <doclint>none</doclint>
                    <failOnError>false</failOnError>
                    <failOnWarnings>false</failOnWarnings>
                </configuration>
                <executions>
                    <execution>
                        <id>central-attach-javadocs</id>
                        <goals>
                            <goal>jar</goal>
                        </goals>
                    </execution>
                </executions>
            </plugin>'

sources_plugins='            <plugin>
                <groupId>org.codehaus.mojo</groupId>
                <artifactId>exec-maven-plugin</artifactId>
                <version>3.5.0</version>
                <executions>
                    <execution>
                        <id>central-sources-jar</id>
                        <phase>prepare-package</phase>
                        <goals>
                            <goal>exec</goal>
                        </goals>
                        <configuration>
                            <executable>${java.home}/bin/jar</executable>
                            <arguments>
                                <argument>cf</argument>
                                <argument>${project.build.directory}/${project.build.finalName}-sources.jar</argument>
                                <argument>-C</argument>
                                <argument>${project.basedir}/src/central-sources</argument>
                                <argument>.</argument>
                            </arguments>
                        </configuration>
                    </execution>
                </executions>
            </plugin>
            <plugin>
                <groupId>org.codehaus.mojo</groupId>
                <artifactId>build-helper-maven-plugin</artifactId>
                <version>3.6.0</version>
                <executions>
                    <execution>
                        <id>attach-central-sources</id>
                        <phase>package</phase>
                        <goals>
                            <goal>attach-artifact</goal>
                        </goals>
                        <configuration>
                            <artifacts>
                                <artifact>
                                    <file>${project.build.directory}/${project.build.finalName}-sources.jar</file>
                                    <type>jar</type>
                                    <classifier>sources</classifier>
                                </artifact>
                            </artifacts>
                        </configuration>
                    </execution>
                </executions>
            </plugin>'

insert_plugins() {
  local pom="$1"
  local snippet="$2"
  awk -v snippet="${snippet}" '
    {
      lines[++n] = $0
    }
    END {
      plugins_at = 0
      project_at = 0
      for (i = 1; i <= n; i++) {
        if (plugins_at == 0 && lines[i] ~ /<plugins[ >]/) plugins_at = i
        if (lines[i] ~ /<\/project>/) project_at = i
      }
      if (plugins_at > 0) {
        indent = lines[plugins_at]
        sub(/[^ \t].*/, "", indent)
        for (i = 1; i <= plugins_at; i++) print lines[i]
        print snippet
        for (i = plugins_at + 1; i <= n; i++) print lines[i]
        exit 0
      }
      if (project_at == 0) {
        print "No </project> in POM" > "/dev/stderr"
        exit 1
      }
      for (i = 1; i < project_at; i++) print lines[i]
      print "    <build>"
      print "        <plugins>"
      print snippet
      print "        </plugins>"
      print "    </build>"
      for (i = project_at; i <= n; i++) print lines[i]
    }
  ' "${pom}" > "${pom}.central-javadoc"
  mv "${pom}.central-javadoc" "${pom}"
}

while IFS= read -r module; do
  [ -n "${module}" ] || continue
  [ "${module}" = "." ] && continue
  pom="${module}/pom.xml"
  if [ ! -f "${pom}" ]; then
    echo "Published module has no POM: ${module}"
    exit 1
  fi
  packaging=$(awk '
    /<parent[ >]/ { in_parent = 1 }
    /<\/parent>/ { in_parent = 0; next }
    in_parent { next }
    /<(dependencies|dependencyManagement|build|profiles|modules)[ >]/ { exit }
    /<packaging[ >]/ {
      line = $0
      sub(/.*<packaging>/, "", line)
      sub(/<\/packaging>.*/, "", line)
      gsub(/[ \t]/, "", line)
      print line
      exit
    }
  ' "${pom}")
  packaging="${packaging:-jar}"
  [ "${packaging}" = "jar" ] || continue
  if [ -d "${module}/src/main/java" ] && find "${module}/src/main/java" -name '*.java' -print -quit | grep -q .; then
    continue
  fi
  if ! grep -q 'src/central-javadoc' "${pom}"; then
    placeholder_java "${module}/src/central-javadoc/org/wildfly/central/CentralPublishedModule.java"
    insert_plugins "${pom}" "${javadoc_plugin}"
    echo "Javadoc placeholder for ${module}"
  fi
  need_sources=0
  if ! grep -q 'maven-shade-plugin' "${pom}"; then
    if [ ! -d "${module}/src/main/resources" ] || ! find "${module}/src/main/resources" -type f -print -quit | grep -q .; then
      need_sources=1
    fi
  fi
  if [ "${need_sources}" -eq 1 ] && ! grep -q 'attach-central-sources' "${pom}"; then
    placeholder_java "${module}/src/central-sources/org/wildfly/central/CentralPublishedModule.java"
    insert_plugins "${pom}" "${sources_plugins}"
    echo "Sources placeholder for ${module}"
  fi
done < "${modules}"
echo "Jar modules without Java sources can publish javadoc"
