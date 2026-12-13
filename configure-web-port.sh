# Sourced by Apache Guacamole 1.6.0 after CATALINA_BASE is generated
# and before Tomcat starts. No root privileges or custom image required.
# Keep the listener fixed at 3000; only the published host port is tunable.
(
    set -e
    config="${CATALINA_BASE:?}/conf/server.xml"
    connector="/Server/Service/Connector[@port='8080']"
    if [ "$(xmlstarlet sel -t -v "count($connector)" "$config")" != 1 ]; then
        echo "ERROR: expected exactly one Tomcat HTTP connector on port 8080." >&2
        exit 1
    fi
    xmlstarlet ed -L -u "$connector/@port" -v 3000 "$config"
    echo "Configured Guacamole HTTP listener on port 3000."
)
