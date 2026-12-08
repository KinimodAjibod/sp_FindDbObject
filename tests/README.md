# Tests for sp_FindDbObject

These scripts create real databases on SQL Server and call `sp_FindDbObject`. They need Docker and a SQL Server image. The default target is SQL Server 2017, which is the minimum supported engine. Database compatibility level is set to 140.

## Run

From the repository root:

```bash
tests/run.sh
```

That pulls `mcr.microsoft.com/mssql/server:2017-latest` if needed, starts a container named `fdo-mssql2017`, installs the procedure into `master`, builds the fixture databases, and runs the assertions. The `sa` password defaults to `FindDbObj_Test_2017!`. Override it with `SQL_PASSWORD` if you start the container yourself with a different password.

Other targets:

```bash
tests/run.sh 2022
tests/run.sh all
```

`all` runs 2017 and then 2022, one container at a time. A 2022 run still creates the fixture databases at compatibility level 140.

The script reuses a container that is already running. To start clean:

```bash
docker rm -f fdo-mssql2017
tests/run.sh
```

## What is covered

`tests/01_setup.sql` creates:

- `fdo_main` and `fdo_other`, so a search can be limited to one database or both
- `fdo_cs`, a case-sensitive database
- a database named `fdo_weird]name`

Inside `fdo_main` it creates a table, view, procedures, scalar / inline / multi-statement functions, DML and database DDL triggers, a synonym, a sequence, an alias type, a table type, a schema, an index, primary key / foreign key / unique / check / default constraints, a statistic, an XML schema collection, a partition function and scheme, Service Broker objects, users, a role, an application role, a certificate-mapped user, a SQL login, graph node and edge tables, and objects whose names contain brackets, quotes, percent signs, underscores, and spaces. It also creates a SQL Agent job and a server DDL trigger.

Columns are checked by name and by type, including `nvarchar(50)`, `nvarchar(max)`, `decimal(10,2)`, `datetime2(3)`, the `integer` alias, and the user-defined alias type.

`tests/02_assert.sql` checks each of those by full name and by a shorter pattern, plus:

- no match, NULL search text, and empty search text
- an unknown method, an unknown object type, a malformed column type, `tempdb`, and a missing database
- search text and a database list that would be dangerous if they were concatenated into SQL
- the old parameter names still work, and the current name wins when both are passed
- `@search_data_type = 'smallmoney'` with no method returns the `smallmoney` table column (`TABLE_COLUMN`, `parent_kind` `TABLE`) and the `smallmoney` output parameter (`OUTPUT_PARAMETER`, `parent_kind` `PROCEDURE`), and no other kinds
- table-type columns are `TABLE_TYPE_COLUMN` with `parent_kind` `TYPE`, view columns are `VIEW_COLUMN` with `parent_kind` `VIEW`, and table-valued function columns are `FUNCTION_COLUMN` with `parent_kind` `FUNCTION`
- input parameters, output parameters, return values, and table-type parameters are `result_kind` `PARAMETER` and name the parameter, the direction, and the owning procedure or function
- an object-type filter with no method returns only that kind of object
- a call with no search text and no type filter raises an error
- every returned type asserts `result_kind` (`TABLE`, `VIEW`, `PROCEDURE`, `COLUMN`, `PARAMETER`, `JOB`, `USER`, `CONSTRAINT`, and the other stable keys)
- `@help = 1` returns the parameter list even when the method argument is NULL
- the caller's database, `NOCOUNT`, `XACT_ABORT`, and isolation level are restored

Features the instance cannot create are recorded in `fdo_main.dbo.fdo_feature_log` and are not failed. On the images used here that includes full-text (the engine is not installed), CLR assemblies (no signed DLL), external tables, and replication filter procedures. Edge constraints are created on SQL Server 2019 and later and skipped on 2017. Plan guides, rules, and columnstore indexes are created when the instance allows them. The assertion script prints that log.

## Run the scripts yourself

If SQL Server is already listening:

```bash
sqlcmd -S localhost -U sa -P 'FindDbObj_Test_2017!' -d master -b -I -f 65001 -i sp_FindDbObject.sql
sqlcmd -S localhost -U sa -P 'FindDbObj_Test_2017!' -d master -b -I -f 65001 -i tests/01_setup.sql
sqlcmd -S localhost -U sa -P 'FindDbObj_Test_2017!' -d master -b -I -f 65001 -i tests/02_assert.sql
```

`-b` makes sqlcmd stop on an error. A passing run prints `ALL TESTS PASSED`.
