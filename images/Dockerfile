# syntax=docker/dockerfile:1

# One Dockerfile, one target per image:
#
#   base ── hadoop ─┬─ namenode, datanode, resourcemanager, nodemanager, historyserver
#                   └─ hive ─┬─ metastore
#                            └─ hiveserver2
#
# Hive 4.2.1 is compiled for Java 21, so every image runs Java 21.

FROM eclipse-temurin:21-jdk-noble AS base
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl netcat-openbsd procps \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --create-home --uid 1001 hadoop
COPY --chmod=755 base/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chmod=755 base/apache-download.sh /usr/local/bin/apache-download.sh
ENTRYPOINT ["entrypoint.sh"]


FROM base AS hadoop
ARG TARGETARCH
ARG HADOOP_VERSION=3.4.3
ENV HADOOP_HOME=/opt/hadoop
ENV HADOOP_CONF_DIR=$HADOOP_HOME/etc/hadoop
ENV PATH=$HADOOP_HOME/bin:$PATH
# Hadoop publishes a separate arm64 build that carries native libraries for that architecture.
RUN suffix=$([ "$TARGETARCH" = arm64 ] && echo -aarch64 || true) \
    && apache-download.sh "hadoop/common/hadoop-$HADOOP_VERSION/hadoop-$HADOOP_VERSION$suffix.tar.gz" sha512 "$HADOOP_HOME" \
    && rm -rf "$HADOOP_HOME/share/doc" \
    && mkdir -p /hadoop/dfs/name /hadoop/dfs/data "$HADOOP_HOME/logs" \
    && chown -R hadoop:hadoop /hadoop "$HADOOP_HOME/logs" "$HADOOP_CONF_DIR"
USER hadoop
WORKDIR /home/hadoop


FROM hadoop AS namenode
COPY --chmod=755 hadoop/bin/start-namenode.sh /usr/local/bin/
EXPOSE 8020 9870
# Healthy means writable: after a restart the NameNode stays in read-only safe mode until DataNodes report in.
HEALTHCHECK --interval=5s --start-period=60s CMD hdfs dfsadmin -safemode get 2> /dev/null | grep -q OFF || exit 1
CMD ["start-namenode.sh"]

FROM hadoop AS datanode
EXPOSE 9864
HEALTHCHECK --interval=5s --start-period=60s CMD curl -fs http://localhost:9864/ > /dev/null || exit 1
CMD ["hdfs", "datanode"]

FROM hadoop AS resourcemanager
EXPOSE 8032 8088
HEALTHCHECK --interval=5s --start-period=60s CMD curl -fs http://localhost:8088/ > /dev/null || exit 1
CMD ["yarn", "resourcemanager"]

FROM hadoop AS nodemanager
EXPOSE 8042
HEALTHCHECK --interval=5s --start-period=60s CMD curl -fs http://localhost:8042/ > /dev/null || exit 1
CMD ["yarn", "nodemanager"]

FROM hadoop AS historyserver
EXPOSE 10020 19888
HEALTHCHECK --interval=5s --start-period=60s CMD curl -fs http://localhost:19888/ > /dev/null || exit 1
CMD ["mapred", "historyserver"]


FROM hadoop AS hive
ARG HIVE_VERSION=4.2.1
ARG TEZ_VERSION=0.10.5
ARG POSTGRES_JDBC_VERSION=42.7.4
ENV HIVE_HOME=/opt/hive
ENV HIVE_CONF_DIR=$HIVE_HOME/conf
ENV TEZ_HOME=/opt/tez
ENV TEZ_CONF_DIR=$HADOOP_CONF_DIR
# The Log4j 2 release bundled with Hive. The build checks it, because the classpath below names its jars.
ARG HIVE_LOG4J_VERSION=2.24.3
# Hive bundles only tez-api. HiveServer2, beeline and the hive CLI all need the rest of Tez.
# This is set on the image, not in a start script, so `docker compose exec ... hive` gets it too (issue #7).
# Hive's Log4j 2 jars are here for plain hadoop and hdfs commands, which lose their own SLF4J
# binding below. Hive's own processes already have these exact paths, so they are not counted twice.
ENV HADOOP_CLASSPATH=$TEZ_HOME/*:$TEZ_HOME/lib/*:$HIVE_HOME/lib/log4j-slf4j-impl-$HIVE_LOG4J_VERSION.jar:$HIVE_HOME/lib/log4j-api-$HIVE_LOG4J_VERSION.jar:$HIVE_HOME/lib/log4j-core-$HIVE_LOG4J_VERSION.jar:$HIVE_HOME/lib/log4j-1.2-api-$HIVE_LOG4J_VERSION.jar
ENV PATH=$HIVE_HOME/bin:$PATH
USER root
# Hadoop, Tez and Hive each ship an SLF4J binding, so every Java process here printed
# "Class path contains multiple SLF4J bindings". Hive's Log4j 2 binding always won; removing
# the other two leaves only it. YARN containers are unaffected: they use Tez's own tarball.
RUN apache-download.sh "hive/hive-$HIVE_VERSION/apache-hive-$HIVE_VERSION-bin.tar.gz" sha256 "$HIVE_HOME" \
    && apache-download.sh "tez/$TEZ_VERSION/apache-tez-$TEZ_VERSION-bin.tar.gz" sha512 "$TEZ_HOME" \
    && jar="https://repo1.maven.org/maven2/org/postgresql/postgresql/$POSTGRES_JDBC_VERSION/postgresql-$POSTGRES_JDBC_VERSION.jar" \
    && curl -fsSL --retry 5 "$jar" -o "$HIVE_HOME/lib/postgresql.jar" \
    && echo "$(curl -fsSL --retry 5 "$jar.sha1")  $HIVE_HOME/lib/postgresql.jar" | sha1sum -c --quiet \
    && ls "$HIVE_HOME/lib/log4j-slf4j-impl-$HIVE_LOG4J_VERSION.jar" "$HIVE_HOME/lib/log4j-api-$HIVE_LOG4J_VERSION.jar" \
          "$HIVE_HOME/lib/log4j-core-$HIVE_LOG4J_VERSION.jar" "$HIVE_HOME/lib/log4j-1.2-api-$HIVE_LOG4J_VERSION.jar" > /dev/null \
    && rm "$TEZ_HOME"/lib/slf4j-reload4j-*.jar "$HADOOP_HOME"/share/hadoop/common/lib/slf4j-reload4j-*.jar
COPY hive/conf/hive-site.xml hive/conf/beeline-site.xml hive/conf/beeline-hs2-connection.xml $HIVE_CONF_DIR/
COPY hive/conf/tez-site.xml $TEZ_CONF_DIR/
RUN chown -R hadoop:hadoop "$HIVE_CONF_DIR" "$TEZ_CONF_DIR"
USER hadoop


FROM hive AS metastore
COPY --chmod=755 hive/bin/start-metastore.sh /usr/local/bin/
EXPOSE 9083
HEALTHCHECK --interval=5s --start-period=120s CMD nc -z localhost 9083 || exit 1
CMD ["start-metastore.sh"]

FROM hive AS hiveserver2
COPY --chmod=755 hive/bin/start-hiveserver2.sh /usr/local/bin/
COPY hive/test-data/ /opt/test-data/
EXPOSE 10000 10002
HEALTHCHECK --interval=5s --start-period=180s CMD curl -fs http://localhost:10002/ > /dev/null || exit 1
CMD ["start-hiveserver2.sh"]
