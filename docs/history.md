# History

How fifteen repositories came to exist, what each one was for, and how they ended up here. All the dates come from the commit history, which is preserved in this repository.

## Before Docker

By 2015 I was building applications on the Hortonworks Data Platform, and the way to get a cluster to develop against was a virtual machine. I wrote a [Vagrantfile generator for HDP](https://github.com/timveil/hdp-vagrant-generator) to make that bearable. Even so, a working cluster meant booting VMs, running Ambari and waiting. That was fine for one cluster, and painful for testing a JDBC driver against three different versions of Hive.

## 2018: one image per daemon

The first commits landed on **18 July 2018**, in five repositories at once: a base image, the NameNode, the DataNode, a Hive base image and a Postgres image for the metastore. Within a week there were five more: the ResourceManager, NodeManager, history server, metastore and HiveServer2. Two of the three busiest days in the whole history fall in that first week.

The design was the one most Docker-for-Hadoop projects used then: **one repository and one image per daemon**, each built `FROM` the one below it:

```
docker-hadoop-base                 Debian, Java 8, the entrypoint
└── docker-hadoop-core             a Hadoop release          (split out in September 2018)
    ├── docker-hadoop-namenode
    ├── docker-hadoop-datanode
    ├── docker-hadoop-resourcemanager
    ├── docker-hadoop-nodemanager
    ├── docker-hadoop-historyserver
    └── docker-hadoop-hive-base    a Hive release and Tez
        ├── docker-hadoop-hive-metastore
        └── docker-hadoop-hive-hs2
docker-hadoop-hive-metastore-db    Postgres with the metastore schema preloaded
```

Each image was tiny. Most were a ten-line Dockerfile and a two-line `run.sh` saying which daemon to start. The interesting parts were shared:

- **[`entrypoint.sh`](../images/base/entrypoint.sh)**, which turns environment variables like `HDFS_CONF_dfs_replication=1` into Hadoop XML configuration. One image could then serve any cluster, with the configuration living in Compose files. The idea came from [big-data-europe/docker-hadoop](https://github.com/big-data-europe/docker-hadoop).
- **Tez**, which arrived in October 2018, because HDP ran Hive on Tez. To get a Tez built against the cluster's own Hadoop version, `hive-base` grew a multi-stage build: compile protobuf 2.5 from source, then compile Tez with Maven, then copy the result into the Hive image. That build was the most fragile part of the project, and `hive-base` has more commits than any other repository (142).
- **The test tables** in [`images/hive/test-data`](../images/hive/test-data): an array, a map, a struct, every primitive type Hive has, and dates and timestamps. They are exactly the cases where JDBC drivers get things wrong, and every HiveServer2 image shipped with them.

**Spark** was started in August 2018 (`docker-hadoop-spark-base` and `-spark-master`, two commits each) and never finished.

On **20 November 2018**, the busiest day in the history with 43 commits, the [`docker-hadoop`](https://github.com/timveil/docker-hadoop) repository appeared. It held no images, only ready-to-run Docker Compose clusters that used them. That is the repository you are reading.

## 2018–2019: a branch for every version

A driver has to work with whatever Hive its users run, so every image repository grew a **branch per version**, and each branch published its own Docker Hub tag, like `timveil/docker-hadoop-namenode:2.8.x`:

| Compose cluster | Hadoop | Hive | Tez |
|---|---|---|---|
| `hadoop-hive-1.2.x` | 2.7.7 | 1.2.2 | 0.9.1 |
| `hadoop-hive-2.3.x` | 2.8.5 | 2.3.7 | 0.9.1 |
| `hadoop-hive-3.1.x-postgres` | 3.2.1 for HDFS and YARN, 3.1.4 inside the Hive images | 3.1.2 | 0.9.2 |

This is where the design started to cost more than it saved. A change to the base image meant rebuilding and pushing every image above it, on every branch, in dependency order, by hand. Fourteen repositories times up to five branches is a lot of `docker push`.

## 2019: Hive from source, and CockroachDB

In **October 2019**, by then at Cockroach Labs, I tried running the Hive Metastore on CockroachDB instead of Postgres. CockroachDB speaks the Postgres wire protocol, but the metastore's schema relies on things it didn't support then, such as hash indexes. The `hadoop-hive-3.1.x-crdb` cluster carried a modified schema and a [list of the incompatibilities](https://github.com/timveil/docker-hadoop/blob/legacy-final/hadoop-hive-3.1.x-crdb/sql/issues.md) worked around along the way. It worked: CockroachDB can serve as a Hive Metastore. The experiment isn't part of the final release, but `git checkout legacy-final` brings it back.

In **November 2019** two branches started building Hive itself from source, from a personal fork of Apache Hive: `hive-base` and `hive-hs2` on `3.1.x-fork`, and the standalone metastore on `hive-metastore-standalone`'s `3.1.x` branch. That fork no longer exists, so those branches are preserved but can't be rebuilt. The standalone metastore never made it to `master`. Its repository's `master` held only a README, and its 16 commits survive here only because the migration copied every branch.

## 2020–2022: winding down

Only 26 commits fall after 2019: version bumps (Hadoop 3.1.3 to 3.1.4, a newer Postgres), merging the CockroachDB work in January 2021, and README fixes. The last commit was on **24 December 2022**. After that the repositories were archived.

## 2026: the final release

Four years later, this repository folds the other fourteen into itself with all 484 of their commits, every branch kept as a `legacy/*` tag, and brings the project up to date one last time:

- **One Dockerfile** with a stage per image replaces fourteen repositories. Versions are build arguments instead of branches.
- **Hadoop 3.4.3, Hive 4.2.1, Tez 0.10.5, Java 21.** Hive 4 is compiled for Java 21, so everything moved to it, and it all runs.
- **Tez from Apache's binary release.** The protobuf-and-Maven build is gone.
- **Stock Postgres**, with Hive's `schematool` creating the schema, instead of a custom database image.
- **Health checks** instead of a polling loop to start things in order.
- **Scaling** DataNodes and NodeManagers, which fixed container names used to prevent.
- **amd64 and arm64**, published to `ghcr.io/timveil/docker-hadoop`.
- **A smoke test** that starts the whole cluster and queries the old JDBC test tables, run in CI.

It also closes the issues people opened over the years:

- **[#7](https://github.com/timveil/docker-hadoop/issues/7)**: the `hive` command failed inside the HiveServer2 container. Tez was on HiveServer2's classpath only.
- **[#6](https://github.com/timveil/docker-hadoop/issues/6)**: the cluster couldn't scale.
- **[#4](https://github.com/timveil/docker-hadoop/issues/4)**: queries that launched jobs failed on Hive 2.3.
- **[#3](https://github.com/timveil/docker-hadoop/issues/3)**: the metastore wouldn't come up in time.

It also closes the two I opened for myself in January 2019, to finish the README and the repository description. Those took a little longer than planned.

Hadoop is mostly history now. Object storage replaced HDFS, and Spark, Trino and Flink replaced MapReduce and Hive-on-Tez for new work. This project is a record of what it took to run that stack.
