[![Gem Version](https://badge.fury.io/rb/pg_objects.svg)](https://badge.fury.io/rb/pg_objects)

# PgObjects

Simple manager for PostgreSQL objects like triggers and functions.

Inspired by https://github.com/neongrau/rails_db_objects

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'pg_objects'
```

And then execute:

```shell
bundle install
```

Or install it yourself as:

```shell
gem install pg_objects
```

Run the installation procedure to initialize directories structure and configuration file:

```shell
bundle exec rails generate pg_objects:install
```

## Supported object types

The following `CREATE` statements are recognized as manageable objects:

`AGGREGATE`, `CONVERSION`, `DOMAIN`, `EVENT TRIGGER`, `EXTENSION`, `FUNCTION`,
`INDEX`, `MATERIALIZED VIEW`, `OPERATOR`, `OPERATOR CLASS`, `POLICY`, `RULE`,
`SEQUENCE`, `TABLE` (including `CREATE TABLE ... AS`), `TEXT SEARCH PARSER`, `TEXT SEARCH TEMPLATE`, `TRIGGER`,
`TYPE` (composite, enum, range, base, and shell forms), `VIEW`.

Files containing any other statement raise
`PgObjects::UnknownObjectTypeError` during loading.

## Usage

Store DB objects as CREATE (or CREATE OR UPDATE) queries in files within a directory structure (default: *db/objects*).

You can control the order of creation by using the directive *depends_on* in an SQL comment:

```sql
--!depends_on my_another_func
CREATE FUNCTION my_func()
...
```

The string after the directive should be the name of the file that the dependency refers to, without the file extension.

### Directive syntax

- The directive must start the line — no leading whitespace.
- Both `--!` (SQL comment) and `#!` prefixes are supported. `#` does not start
  a comment in SQL, though, so use `--!` in files that are scanned by
  [automatic dependency detection](#automatic-dependency-detection).
- List several dependencies on one line, separated by commas and/or whitespace,
  or use a separate directive line for each:

```sql
--!depends_on func_a, func_b, func_c
--!depends_on func_d
#!depends_on func_e
CREATE FUNCTION my_func()
...
```

### Automatic dependency detection

Instead of listing every dependency by hand, you can let the gem find them in
the SQL itself. The feature is opt-in:

```ruby
PgObjects.configure do |config|
  config.auto_detect_dependencies = true # default: false
end
```

or `auto_detect_dependencies: true` in `pg_objects.yml`.

With the flag on, every object file is parsed with
[pg_query](https://github.com/pganalyze/pg_query) and the objects it refers to
are created first, in addition to anything listed in `--!depends_on`. Files
with no dependencies between them keep their usual (sorted path) order.

#### What is detected

| Object | Detected references |
| --- | --- |
| `VIEW`, `MATERIALIZED VIEW`, `CREATE TABLE ... AS` | tables, views, functions and types used in the query; an unqualified name that refers to a CTE visible at that point (PostgreSQL scoping) is not a table reference |
| `INDEX` | the indexed table, functions and types in index expressions and the `WHERE` clause |
| `TRIGGER` | the table, the `FROM` table of a constraint trigger, the `WHEN` condition, the `EXECUTE FUNCTION` function |
| `TABLE` | column types, `REFERENCES` targets, functions in `DEFAULT` / `CHECK` / generated columns and partition bounds and keys, `INHERITS`, `LIKE`, `PARTITION OF`, `OF type` |
| `FUNCTION` | argument types (the table of a `%TYPE` argument), functions and types in argument defaults, the return type and `RETURNS TABLE` columns (`RETURNS SETOF users` counts as `users`); the body of a `LANGUAGE sql` function (see below) |
| `DOMAIN` | the base type, `CHECK` and `DEFAULT` expressions |
| `TYPE` | attribute types (composite), subtype and `subtype_diff` / `canonical` functions (range), I/O and other support functions, `ELEMENT` / `LIKE` types (base); nothing for an enum or shell type |
| `SEQUENCE`, `EXTENSION` | nothing: `AS type` and `OWNED BY table.column` of a sequence add no dependency |
| `AGGREGATE` | argument and state types, support functions, `SORTOP` |
| `OPERATOR` | the implementing function, `RESTRICT` / `JOIN` functions, argument types |
| `OPERATOR CLASS` | the indexed type, operators, support functions, `STORAGE` type |
| `POLICY` | the table, `USING` and `WITH CHECK` expressions |
| `RULE` | the table, `WHERE` condition and every action (`NEW` / `OLD` ignored) |
| `EVENT TRIGGER`, `CONVERSION`, `TEXT SEARCH PARSER`, `TEXT SEARCH TEMPLATE` | their functions |

Every statement in a file is scanned, not only the first one, so a file like

```sql
CREATE TABLE orders (id bigint PRIMARY KEY, user_id bigint);
CREATE INDEX orders_user_idx ON orders (user_id);
ALTER TABLE orders ADD FOREIGN KEY (user_id) REFERENCES users (id);
GRANT SELECT ON orders TO reporting;
```

depends on `users`. Statements that define no object (`ALTER TABLE`, `GRANT`,
`INSERT`, `COMMENT ON`, ...) contribute the tables, functions and types they
use: table names (`INSERT INTO`, `GRANT ... ON TABLE`, `REFERENCES`), function
calls and type names in expressions and column definitions. They also
contribute the object they target:

- `GRANT` / `REVOKE` on a table, sequence, function, procedure, routine, type
  or domain;
- `ALTER FUNCTION`, `ALTER PROCEDURE`, `ALTER ROUTINE`, `ALTER AGGREGATE`,
  `ALTER OPERATOR` (attribute changes, `OWNER TO`, `SET SCHEMA`; not
  `RENAME TO`), and `OWNER TO` / `SET SCHEMA` of a table, view, materialized
  view, sequence, type or domain;
- `COMMENT ON` a function, aggregate, procedure, routine, operator, table,
  view, materialized view, sequence, foreign table, type or domain; a comment
  on a column, constraint, trigger, policy or rule refers to its table.

Objects defined by any statement of a file can be referenced by other files.
A file that is empty or holds only comments is still run, with nothing
detected.

#### How references are resolved

Detected references are resolved leniently, unlike `--!depends_on`, which
raises when its target is missing or ambiguous:

- A reference is matched only against objects of the same kind: relations
  (tables, views, materialized views, sequences), functions (including
  aggregates), types (including domains and the row types of tables and
  views) and operators. A table and a function both named `foo` never mix.
- A reference that matches no loaded object is **skipped**: built-in
  functions and types, tables created by migrations, extension objects.
- References to the file's own objects (a recursive function, a
  self-referencing foreign key) are **skipped**.
- A name matching several objects (function overloads in separate files)
  depends on **all** of them, since argument types are not compared.
- A type named in the signature of a `LANGUAGE c` or `LANGUAGE internal`
  function resolves only to a shell type (`CREATE TYPE b;`) when one is
  loaded. A base type and its I/O functions, or a range type and its
  `canonical` function, refer to each other; PostgreSQL breaks that cycle with
  a shell type, and so does detection: the order becomes shell type, then the
  functions, then the full type. A file counts as a shell type only if all its
  definitions of that name are shells, so a file declaring `CREATE TYPE b;`
  and then defining `b` fully provides the full type. Every other reference
  to the type (a table column, a `::b` cast, an SQL function) still waits for
  the full type.
- Objects in the `before` and `after` sets are never loaded together, so a
  reference across the two sets is **skipped**.
- A cycle made of detected dependencies raises
  `PgObjects::CyclicDependencyError`, the same as for explicit ones. Break it
  with `--!ignore_dependency` (see below).

#### Function bodies

The body of a SQL-language function (`LANGUAGE sql` with a `$$` body,
`BEGIN ATOMIC ... END`, or `RETURN expr`) is parsed and its references
count. A string body is skipped when an argument has a polymorphic type
(`anyelement`, `anyarray`, ...), because PostgreSQL then does not analyse it
either; so is a string body that fails to parse. The body of a PL/pgSQL
function, or one in any other language, is **not** scanned: only its
signature is. PostgreSQL itself does not check a PL/pgSQL body when the
function is created, and objects it uses are looked up only when it runs.
Scanning it would add dependencies that PostgreSQL does not need, and two
PL/pgSQL functions calling each other would give a false cycle. If a PL/pgSQL function must still come after some
object, list it in `--!depends_on`.

#### Directives

Two directives adjust detection for a single file. They follow the same
syntax as `depends_on` (start of line, one or more names separated by commas
and/or whitespace) and do nothing when `auto_detect_dependencies` is off.
Write them, and every other directive of a scanned file, with `--!`: a `#!`
line is not valid SQL, so the whole file fails to parse and is left out of
detection (see [Known limitations](#known-limitations)).

```sql
--!ignore_dependency audit_log, legacy_fn
--!no_auto_dependencies order is managed by hand here
```

- `ignore_dependency` drops the detected dependencies on the named objects.
  A name matches a candidate file by any of its names: the forms `depends_on`
  accepts (file name, file path, object name, schema-qualified object name)
  and the names of the object the reference resolved to in that file, which
  may be defined by a later statement: its name, its schema-qualified name
  and, when it is unqualified or in `public`, its `public.` form. Names carry
  no kind: ignoring `foo` also drops a dependency on a table `foo`. Names
  that match nothing are ignored.
- `no_auto_dependencies` turns detection off for this file: it gets no
  detected dependencies (other files may still depend on it). Text after
  the directive is allowed as a note.

Neither directive affects `--!depends_on`, which always applies.

#### Seeing detected dependencies

Each detected dependency is logged at debug level, in the regular output
(unless `silent` is on):

```
== [DEBUG] detected dependency orders_view -> users (users.sql) ================
== [DEBUG] detected dependency report -> f (2 candidates: f_int.sql, f_text.sql)
== [DEBUG] ignored detected dependency pong -> ping (ping.sql) =================
```

The line names the referring file, the referenced name and the file(s) it
resolved to. References that resolved to nothing are not logged.

#### Known limitations

- Unqualified names resolve only against objects that are unqualified or
  qualified with `public.`; `users` does not match `app.users` even when
  `app` is on the `search_path`. Use qualified names in such files, or
  `--!depends_on`.
- `nextval('my_seq')` and other names inside string literals are not
  detected.
- Custom operators used in expressions (`a === b` in a view or SQL function)
  are not detected; only operator classes and `SORTOP` refer to operators.
- An operator's `COMMUTATOR` and `NEGATOR` are not dependencies: PostgreSQL
  creates a missing one as a shell, and a pair naming each other would form a
  cycle.
- Two overloads of one function in separate files whose SQL bodies both call
  that name depend on each other and raise `CyclicDependencyError`; use
  `--!ignore_dependency` on one of them.
- A file pg_query cannot parse as a whole (a `#!` directive line, a psql
  meta-command such as `\connect`, a syntax error) is left out of detection
  entirely: it gets no detected dependencies, and references from other files
  to its objects resolve to nothing and are skipped. It is still run, ordered
  only by `--!depends_on`, so list its dependencies there, and add it to the
  `--!depends_on` of the files that use it.
- `CREATE SEQUENCE` detects nothing: neither its `AS` type nor its
  `OWNED BY` table becomes a dependency.
- Sequences answer to type references as well as relation references, like
  tables and views (whose row types are types), although a sequence has no
  row type: a reference to a type also matches a sequence of the same name.
- An unqualified built-in type name (`text`, `date`, `uuid`, `money`,
  `point`, ...) matches a managed table, view or type of the same name:
  PostgreSQL looks in `pg_catalog` first, which is not modelled. Only the
  SQL-standard spellings (`int`, `varchar`, `timestamp`, `boolean`, ...) and
  names qualified with `pg_catalog.` are known to be built-in.
- An index that uses a custom operator class gets no dependency on it, and
  operator classes cannot be the target of a detected reference.
- Some statements create objects that other files cannot resolve to, because
  they are not recorded as definitions: elements of `CREATE SCHEMA ...
  CREATE TABLE ...`, the new name of `ALTER ... RENAME`, and the table of
  `SELECT ... INTO`.

## Configuration

You have the option to configure the gem using either a YAML file or a Ruby initializer. The priority order for configuration is as follows:
1. Ruby initializer
2. YAML config
3. Default values

### YAML

Create `pg_objects.yml` in the application *config* directory.

The file is loaded on first configuration access and resolved against
`Rails.root` in Rails applications, so it is found even when the gem is
required before the process changes into the app root (e.g. under the Spring
preloader). Outside Rails the path is relative to the current working
directory.

```yaml
# pg_objects.yml

# Specify the directories where the DB objects files are located
directories:
  before: path/to/objects/before # executed before the migrations
  after: path/to/objects/after # executed after the migrations

# Specify the file extensions of the DB objects files
extensions:
  - sql
  - txt

# Suppress non-error output to console (error messages are always printed)
silent: false

# Whether to wrap each object-creation run in a database transaction so a
# failure rolls back everything created in that run (default: true).
# Note: some PostgreSQL statements cannot run inside a transaction
# (e.g. CREATE INDEX CONCURRENTLY, VACUUM) — set to false if your
# object files contain them.
transactional: true

# Whether to install the Rake hooks that auto-create objects (default: true)
auto_hook_migrations: true

# Order objects by references found in their SQL as well as by
# --!depends_on directives (default: false), see "Automatic dependency detection"
auto_detect_dependencies: false
```

### Initializer

Create file in *config/initializers* directory with the following content:

```ruby
PgObjects.configure do |config|
  config.before_path = 'path/to/objects/before' # default: 'db/objects/before'
  config.after_path = 'path/to/objects/after' # default: 'db/objects/after'
  config.extensions = ['sql', 'txt'] # default: 'sql'
  config.silent = true # suppress non-error output to console (errors are always printed), default: false
  config.transactional = false # opt out of the wrapping transaction, default: true
  config.auto_detect_dependencies = true # order objects by references found in their SQL, default: false
end
```

Otherwise, the default values will be used.

Please make sure to verify that the specified directories actually exist.

> [!NOTE]
> Object creation runs inside a single database transaction by default, so a
> failure mid-run rolls back every object created in that run. PostgreSQL
> rejects some statements inside a transaction block — for example
> `CREATE INDEX CONCURRENTLY`, `VACUUM`, or `ALTER TYPE ... ADD VALUE` on
> PostgreSQL versions before 12. If your object files contain such statements,
> set `config.transactional = false`.

### Rake tasks that trigger object creation

Object creation is hooked into Rake tasks. By default:

| Task | `before` objects | `after` objects |
| --- | :---: | :---: |
| `db:migrate` | ✓ | ✓ |
| `db:schema:load` | | ✓ |
| `db:migrate:redo` | ✓ | ✓ |

`db:rollback` is **not** hooked — rolling a migration back should not recreate
objects.

You can also invoke the underlying tasks directly: `db:create_objects:before`
and `db:create_objects:after`.

### Multiple databases

By default objects are created over the global connection
(`ActiveRecord::Base.connection`). In a Rails multi-database setup, target a
specific database by passing its connection to the manager:

```ruby
PgObjects::Manager.new(connection: AnimalsRecord.connection).load_files(:before).create_objects
```

For the rake tasks, set `PG_OBJECTS_CONNECTION_CLASS` to the name of the
Active Record class whose connection should be used:

```sh
PG_OBJECTS_CONNECTION_CLASS=AnimalsRecord bin/rails db:create_objects:before
```

To disable all hooks entirely, set `auto_hook_migrations` to `false` in an
initializer; then create objects only by invoking those tasks manually:

```ruby
PgObjects.configure do |config|
  config.auto_hook_migrations = false # default: true
end
```

### Re-running and idempotency

The hooked tasks re-execute **every** object file on each run — the gem keeps
no state about what was already created. Files must therefore contain
re-runnable (idempotent) SQL, or the second `db:migrate` fails with errors
like `relation "..." already exists`.

What PostgreSQL offers per object type:

| Object type | Idempotent form |
| --- | --- |
| `FUNCTION`, `VIEW` | `CREATE OR REPLACE` |
| `RULE` | `CREATE OR REPLACE` |
| `AGGREGATE` | `CREATE OR REPLACE` (PostgreSQL 12+) |
| `TRIGGER` | `CREATE OR REPLACE` (PostgreSQL 14+), otherwise drop-and-recreate |
| `TABLE`, `INDEX`, `SEQUENCE`, `MATERIALIZED VIEW`, `EXTENSION` | `IF NOT EXISTS` |
| `TYPE`, `DOMAIN`, `POLICY`, `CONVERSION`, `OPERATOR`, `OPERATOR CLASS`, `EVENT TRIGGER`, `TEXT SEARCH PARSER/TEMPLATE` | none — use a guard (below) |

For types without an idempotent form, either drop first:

```sql
DROP POLICY IF EXISTS user_policy ON users;
CREATE POLICY user_policy ON users USING (user_id = current_user_id());
```

or swallow the duplicate error in a `DO` block:

```sql
DO $$ BEGIN
  CREATE TYPE mood AS ENUM ('sad', 'ok', 'happy');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
```

> [!NOTE]
> Object files are classified by parsing their **first** statement. When that
> statement is a `DROP` or a `DO` block (as in the guards above), the SQL
> object name cannot be extracted. The file still executes normally, but it
> can only be referenced by its **file identifiers** — the extensionless file
> name or the file path — while `--!depends_on` directives referring to the
> SQL object name (or its schema-qualified form) will not match it.
> The plain `IF NOT EXISTS` / `OR REPLACE` forms keep full name resolution.

Also note that object creation runs inside a single transaction by default
(see above), so one failing statement rolls back the entire run — a
half-idempotent set of files either all applies or not at all.

Override `hook_tasks` to customize which tasks/stages are hooked (e.g. an empty
hash also disables all hooks). Configure it in a Rails initializer: the hooks are installed when the
gem's rake tasks load, which happens after initializers run, so an initializer
value is always picked up. Changing `hook_tasks` later (after task loading) has
no effect on which hooks are installed.

```ruby
PgObjects.configure do |config|
  config.hook_tasks = {
    'db:migrate' => %i[before after],
    'db:schema:load' => %i[after]
  }
end
```

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake spec` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and tags, and push the `.gem` file to [rubygems.org](https://rubygems.org).

### Specs against a real PostgreSQL

The specs in `spec/pg/` run object files through `PgObjects::Manager`
against a real database, to check that PostgreSQL accepts the order the gem
picks. They are skipped unless `PG_OBJECTS_DATABASE_URL` is set, so the
regular `bundle exec rspec` needs no database. To run them, point the
variable at a scratch database the user may create schemas in:

```shell
createdb pg_objects_test
PG_OBJECTS_DATABASE_URL=postgresql://postgres@localhost:5432/pg_objects_test bundle exec rspec spec/pg
```

or, with Docker:

```shell
docker run --rm -d --name pg_objects_test -p 5432:5432 \
  -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=pg_objects_test postgres:17
PG_OBJECTS_DATABASE_URL=postgresql://postgres:postgres@localhost:5432/pg_objects_test bundle exec rspec spec/pg
```

Each example creates its objects in a fresh schema, which is dropped
afterwards, so the database stays empty between runs. CI runs these specs
against PostgreSQL 14 to 18.

### Performance Benchmarking

You can measure the performance of query parsing including file I/O operations using the included benchmark tool:

```shell
# Run the benchmark
bundle exec rake benchmark

# Or run directly
bundle exec bin/benchmark
```

The benchmark measures:

- **File I/O Performance**: Time to read SQL files from disk
- **SQL Parsing Performance**: Time to parse SQL queries using pg_query
- **Dependency Extraction Performance**: Time to extract `--!depends_on` directives from comments
- **Full Workflow Performance**: Combined time for file I/O, parsing, and dependency extraction
- **Memory Usage**: Memory consumption during the parsing process

The benchmark creates temporary SQL files of various sizes and complexities to provide realistic performance metrics. Results include throughput (files/objects per second) and average processing time per file.

Example output:
```
PG Objects Performance Benchmark
==================================================

File I/O Performance:
  Files processed: 59
  Time: 0.0005s
  Throughput: 108574.84 files/s

Parsing Performance:
  Files processed: 59
  Successful parses: 59
  Parse errors: 0
  Time: 0.0092s
  Throughput: 6411.8 files/s

Full Workflow Performance:
  Objects processed: 59
  Time: 0.0083s
  Throughput: 7105.78 objects/s
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/marinazzio/pg_objects.

Every pull request that changes gem behavior must add an entry to the
`[Unreleased]` section of [CHANGELOG.md](CHANGELOG.md) (following the
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format). Pure
refactorings, spec-only, and dependency-bump PRs may skip this.

## Releasing

1. Move the `[Unreleased]` entries in `CHANGELOG.md` under a new version
   heading with the release date, and update the comparison links at the
   bottom of the file.
2. Bump `PgObjects::VERSION` in `lib/pg_objects/version.rb` accordingly
   (semantic versioning).
3. Tag the commit `vX.Y.Z` and publish a GitHub release — the publish
   workflow builds and pushes the gem to RubyGems.
