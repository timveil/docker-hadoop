# docker-hadoop

> **Final release, December 2026. This repository is archived and no longer maintained.**

A complete Hadoop and Hive cluster (HDFS, YARN, MapReduce, the Hive Metastore, HiveServer2 and Tez) that starts on a laptop with one command.

I built this between 2018 and 2022 so I could test software that talked to Hive over JDBC against a real cluster in minutes rather than hours. It grew to fifteen repositories: one per image, plus a branch for every Hadoop and Hive version I needed. This repository is the last version of all of it. Every one of those repositories is folded in here with its full history, the images are updated one final time to current Hadoop, Hive and Java, and the project is documented the way I always meant to.

- [Why it existed](#why-it-existed)
- [Quick start](#quick-start)
- [What's in the cluster](#whats-in-the-cluster)
- [How it works](#how-it-works)
- [Configuration](#configuration)
- [The smoke test](#the-smoke-test)
- [History](#history), with the long version in [docs/history.md](docs/history.md)
- [Browsing the original repositories](#browsing-the-original-repositories)

## Why it existed

At Hortonworks I built applications on top of the Hortonworks Data Platform (HDP), mostly applications that reached Hive through JDBC. That work produced two other projects:

- [hive-jdbc-uber-jar](https://github.com/timveil/hive-jdbc-uber-jar) (2014): the Hive JDBC driver and every dependency it needs in one jar, from back when Hive's own "standalone" jar was missing some of them.
- [hive-jdbc-driver](https://github.com/timveil/hive-jdbc-driver): a Hive JDBC driver rewritten from the ground up on nothing but Hive's Thrift interface. With no Hadoop or Hive dependencies, it is a fraction of the size and avoids classpath conflicts.

A JDBC driver can only be tested against the real thing. You need a HiveServer2 backed by a metastore, a query engine that launches real jobs, and tables full of awkward types: arrays, maps, structs, decimals, timestamps. The driver also had to work with every Hive version customers ran, so I needed several such clusters, side by side.

Standing up an HDP cluster, even a Vagrant one, took the better part of an afternoon. Docker brought that down to a few minutes, and to one `docker compose up` per Hadoop and Hive version. The tables in [`images/hive/test-data`](images/hive/test-data) are the ones I used to exercise the drivers. They still ship with HiveServer2, and the smoke test still queries them.

## Quick start

You need Docker with about 8 GB of memory available to it.

```bash
git clone https://github.com/timveil/docker-hadoop.git
cd docker-hadoop
docker compose up -d --wait
```

`--wait` returns once every service passes its health check, usually within two or three minutes. Then connect with beeline:

```bash
docker compose exec hiveserver2 beeline
```

Inside the cluster, `beeline` and `hive` connect to HiveServer2 on their own.

```sql
CREATE TABLE pokes (foo INT, bar STRING);
INSERT INTO pokes VALUES (1, 'one'), (2, 'two');
SELECT bar, count(*) FROM pokes GROUP BY bar;  -- runs as a Tez job on YARN
```

Or point any JDBC client on your machine at `jdbc:hive2://localhost:10000`. That was the whole point.

| Web UI | URL |
|---|---|
| HDFS NameNode | http://localhost:9870 |
| YARN ResourceManager | http://localhost:8088 |
| MapReduce JobHistory | http://localhost:19888 |
| HiveServer2 | http://localhost:10002 |

More DataNodes or NodeManagers:

```bash
docker compose up -d --wait --scale datanode=3 --scale nodemanager=2
```

`docker compose stop` and `start` keep everything. `docker compose down -v` throws the cluster away.

By default compose pulls the published images from `ghcr.io/timveil/docker-hadoop`. Add `--build` to build them from [`images/`](images) instead.

## What's in the cluster

```mermaid
flowchart LR
    client([JDBC client / beeline]) -->|10000| hs2[hiveserver2]
    hs2 -->|thrift 9083| ms[metastore]
    ms --> db[(metastore-db<br/>Postgres)]
    hs2 -->|submits Tez jobs| rm[resourcemanager]
    rm --> nm[nodemanager ×N]
    nm -->|read / write| hdfs
    hs2 --> hdfs
    subgraph hdfs [HDFS]
        nn[namenode] --- dn[datanode ×N]
    end
    hist[historyserver] --> hdfs
```

| Service | Image | What it does |
|---|---|---|
| `namenode` | `namenode` | HDFS metadata: the directory tree and where every block lives |
| `datanode` | `datanode` | HDFS block storage. Scales. |
| `resourcemanager` | `resourcemanager` | YARN: schedules work across the NodeManagers |
| `nodemanager` | `nodemanager` | YARN: runs the containers that do the work. Scales. |
| `historyserver` | `historyserver` | Keeps a record of finished MapReduce jobs |
| `metastore-db` | `postgres:17` | Stores the Hive Metastore's tables, columns and partitions |
| `metastore` | `metastore` | Hive Metastore: the catalog every Hive query consults |
| `hiveserver2` | `hiveserver2` | Accepts JDBC connections, plans queries, and runs them as Tez jobs on YARN |

Versions in this release: Hadoop 3.4.3, Hive 4.2.1, Tez 0.10.5, Java 21, Postgres 17, for `linux/amd64` and `linux/arm64`.

## How it works

### One Dockerfile, layered

Each image used to be its own repository, built `FROM` the one below it and pushed to Docker Hub in the right order by hand. They are now stages of a single [`images/Dockerfile`](images/Dockerfile):

```
base ── hadoop ─┬─ namenode, datanode, resourcemanager, nodemanager, historyserver
                └─ hive ─┬─ metastore
                         └─ hiveserver2
```

- `base` is Java 21 plus the two scripts every image needs.
- `hadoop` adds the Hadoop release.
- `hive` adds Hive, Tez and the Postgres JDBC driver.

Each leaf stage only says which daemon to run, which port to expose, and how to check that it is healthy. Every image runs as an unprivileged `hadoop` user.

Releases are downloaded from `archive.apache.org`, which keeps every Apache release permanently, and are checked against Apache's published checksums. The faster mirrors delete old versions, which would eventually break the build.

### Configuration through environment variables

Hadoop and Hive are configured through XML files: `core-site.xml`, `hdfs-site.xml`, `yarn-site.xml`, `hive-site.xml` and so on. Baking those into images means a new image for every setting you change. Instead, every container starts with [`entrypoint.sh`](images/base/entrypoint.sh), which turns environment variables into XML properties before starting the daemon:

```properties
HDFS_CONF_dfs_replication=1
```

becomes

```xml
<property><name>dfs.replication</name><value>1</value></property>
```

in `hdfs-site.xml`. That lets one image serve any cluster, and the whole configuration lives in two plain text files, [`config/hadoop.env`](config/hadoop.env) and [`config/hive.env`](config/hive.env). The rules are in [Configuration](#configuration).

This idea came from [big-data-europe/docker-hadoop](https://github.com/big-data-europe/docker-hadoop), which got me started.

### Startup order

A Hadoop cluster has to start in order: the NameNode before anything that uses HDFS, the metastore's database before the metastore, the metastore before HiveServer2. The original images handled this with a loop that polled ports and gave up after a while, which is where the "metastore:9083 is not available yet" errors came from ([#3](https://github.com/timveil/docker-hadoop/issues/3)).

Now every image declares a health check, and [`compose.yml`](compose.yml) starts each service only once the services it depends on are healthy.

### Jobs that run once, on first start

- **The NameNode formats HDFS** the first time it starts, and never again.
- **The metastore creates its schema** in Postgres with Hive's `schematool`, or upgrades it if it already exists. This used to be a separate Postgres image holding a copy of the schema SQL.
- **HiveServer2 uploads Tez to HDFS**, because YARN containers download the Tez runtime from there when a query runs.

## Configuration

Each variable's prefix chooses the file:

| Prefix | File |
|---|---|
| `CORE_CONF_` | `core-site.xml` |
| `HDFS_CONF_` | `hdfs-site.xml` |
| `YARN_CONF_` | `yarn-site.xml` |
| `MAPRED_CONF_` | `mapred-site.xml` |
| `HTTPFS_CONF_` | `httpfs-site.xml` |
| `KMS_CONF_` | `kms-site.xml` |
| `HIVE_SITE_CONF_` | `hive-site.xml` |

The rest of the name is the property, with three substitutions, because environment variable names can't contain dots or dashes:

| In the variable | In the property |
|---|---|
| `_` | `.` |
| `__` | `_` |
| `___` | `-` |

So `YARN_CONF_yarn_nodemanager_resource_memory___mb=4096` sets `yarn.nodemanager.resource.memory-mb`.

To change the cluster, edit [`config/hadoop.env`](config/hadoop.env) or [`config/hive.env`](config/hive.env) and run `docker compose up -d` again. Each container prints the properties it wrote when it starts (`docker compose logs namenode`), with passwords masked.

## The smoke test

[`tests/smoke.sh`](tests/smoke.sh) builds every image, starts a cluster with two DataNodes and two NodeManagers, and checks:

- HDFS and YARN see every node.
- A MapReduce job runs.
- The JDBC driver test tables load, and Hive on Tez returns the right rows, array elements, map values, struct fields and dates.
- The `hive` command works inside the HiveServer2 container.
- The cluster keeps its data, in HDFS and in the metastore, across `docker compose stop` and `start`.

It runs on every pull request, and again before each release publishes the images.

## History

| | |
|---|---|
| **2018** | July: the first images (base, NameNode, DataNode, Hive, a metastore database) appear in a single week. October: Hive moves to Tez, built from source in a multi-stage build. November: the `docker-hadoop` repository with ready-made Compose clusters. 353 commits that year. |
| **2018–2019** | A branch per version in every repository: Hadoop 2.7 with Hive 1.2, Hadoop 2.8 with Hive 2.3, Hadoop 3.1 with Hive 3.1, then Hadoop 3.2. |
| **2019** | October: running the Hive Metastore on CockroachDB. November: building Hive from source, for a standalone metastore. |
| **2020–2022** | Version bumps and a final round of cleanup. The last commit is in December 2022, then the repositories were archived. |
| **2026** | This release. |

The full story is in [docs/history.md](docs/history.md).

### What changed in the final release

| | Before | Now |
|---|---|---|
| Repositories | 15, one per image | 1 |
| Versions | A git branch per Hadoop and Hive version | Build arguments in one Dockerfile |
| Hadoop / Hive / Tez | 3.2.1 / 3.1.2 / 0.9.2 | 3.4.3 / 4.2.1 / 0.10.5 |
| Java | 8 | 21 |
| Tez | Compiled from source with protobuf 2.5 | Apache's binary release |
| Metastore database | A custom Postgres image holding the schema | Stock Postgres. `schematool` creates the schema. |
| Startup order | Polling ports in a loop | Health checks and `depends_on` |
| Scaling | Not possible: container names were fixed | `--scale datanode=N nodemanager=N` |
| Architectures | amd64 | amd64 and arm64 |
| Registry | Docker Hub, `timveil/docker-hadoop-*` | `ghcr.io/timveil/docker-hadoop/*` |
| Tests | Me, by hand | `tests/smoke.sh`, in CI |

Spark images were started in 2018 and never finished. They aren't part of this release but survive in the history.

## Browsing the original repositories

Every original repository's history is in this one. Each directory under `images/` was a repository, and its whole history comes along with it:

```bash
git log --follow images/hive/test-data/data-type-test.sql
```

Every branch of every original repository is preserved as a tag named `legacy/<repository>/<branch>`:

```bash
git tag -l 'legacy/*'                          # all 54
git checkout legacy/hive-base/2.3.x            # Hive 2.3 as it was
git checkout legacy-final                      # every repository's last state, side by side
```

| Original repository | Tags |
|---|---|
| `docker-hadoop` | `legacy/docker-hadoop/master` |
| `docker-hadoop-base` | `legacy/base/master` |
| `docker-hadoop-core` | `legacy/core/{2.7.x,2.8.x,3.1.x,3.2.x,master}` |
| `docker-hadoop-namenode`, `-datanode`, `-resourcemanager`, `-nodemanager`, `-historyserver` | `legacy/<name>/{2.7.x,2.8.x,3.1.x,3.2.x,master}` |
| `docker-hadoop-hive-base`, `-hive-hs2` | `legacy/<name>/{1.2.x,2.3.x,3.1.x,3.1.x-fork,master}` |
| `docker-hadoop-hive-metastore`, `-hive-metastore-db` | `legacy/<name>/{1.2.x,2.3.x,3.1.x,master}` |
| `docker-hadoop-hive-metastore-standalone` | `legacy/hive-metastore-standalone/{3.1.x,master}` |
| `docker-hadoop-spark-base`, `-spark-master` | `legacy/<name>/master` |

The images the original repositories published to Docker Hub as `timveil/docker-hadoop-*` are still there, unchanged.

## Credits

Built by Tim Veil from 2018 to 2022. The final release was put together in 2026 with [Claude](https://claude.com/claude-code): consolidating the repositories, upgrading the stack, adding the smoke test, and writing this documentation.

Thanks to [big-data-europe/docker-hadoop](https://github.com/big-data-europe/docker-hadoop) and its many forks for the starting point.

## License

[Apache License 2.0](LICENSE), the same license as Hadoop, Hive and Tez.
