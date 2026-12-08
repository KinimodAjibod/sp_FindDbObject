# sp_FindDbObject

SQL Server stored procedure that finds objects, columns, module text, SQL Agent jobs, and principals.

Version 2.0.0. The minimum engine is SQL Server 2017 (compatibility level 140). Install the script in a database at compatibility level 130 or higher; `master` on SQL Server 2017 is already 140.

```sql
EXEC dbo.sp_FindDbObject
    @search_value = N'Customer',
    @search_database = N'AdventureWorks';

EXEC dbo.sp_FindDbObject @help = 1;
```

`@search_value` is a literal substring. `%`, `_`, `[`, and `\` match those characters; do not add your own wildcards. NULL or `N''` does not filter by name.

## Parameters

| Parameter | Purpose |
| --- | --- |
| `@search_value` | Literal substring. Matched against names and, for modules, definitions. |
| `@search_method` | What to search. Preferred spelling. |
| `@search_metod` | Legacy spelling of `@search_method`. Still accepted. Ignored when `@search_method` is set. Default `object;job;column`. |
| `@search_object_data_type` | Limits object categories. Legacy codes (`U`, `V`, `P`, `FN`, ...) or names (`table`, `view`, `function`, `trigger`, `index`). Does not filter column, job, or user rows. |
| `@search_column_data_type` | Column types such as `int`, `integer`, `nvarchar(50)`, `nvarchar(max)`, `decimal(10,2)`, `datetime2(3)`, or an alias type name. |
| `@search_database` | Comma or semicolon separated database list. NULL searches every online database except `tempdb`. `[Name]` brackets are accepted. |
| `@include_system` | `1` includes shipped objects and fixed principals. Default `0`. A name search can still match a system object. |
| `@help` | `1` returns help and does not search. |

Methods: `all`, `object`, `column`, `job`, `user`, `permission`, `schema`, `index`, `statistic`, `type`, `constraint`, `trigger`, `xml_schema`, `assembly`, `partition`, `fulltext`, `broker`.

`object` covers tables, views, procedures, functions, DML triggers, database DDL triggers, synonyms, sequences, alias and table types, constraints, schemas, indexes, statistics, XML schema collections, assemblies, partition functions and schemes, full-text catalogs and indexes, Service Broker objects, plan guides, and text in modules, check constraints, and defaults. Server DDL triggers are included when `@search_database` is NULL or includes `master`. Agent jobs live in `msdb` and are searched whenever the job method is requested, including the default method list.

## Result

One result set:

`database_name`, `schema_name`, `object_name`, `object_type`, `type_code`, `parent_schema`, `parent_name`, `detail`, `match_on`, `definition`

`match_on` is `name`, `definition`, `data_type`, `catalog`, `command`, `step_name`, `securable`, or `permission`. Server principals and server DDL triggers have a NULL `database_name`. Jobs use `msdb`. Reading module text requires `VIEW DEFINITION`.

## Changes from 1.x

Version 1 returned a different result set for each method, built SQL with `EXEC (@sql)`, read `sys.sysobjects` and `sys.syscomments`, and left `@search_column_data_type` unfinished. Version 2 returns one result set, uses `sys` catalog views, runs dynamic SQL through `sp_executesql` with `QUOTENAME` around database names, and applies the column type filter including length, precision, and scale. Unknown methods and object types raise an error. Shipped objects are omitted unless `@include_system = 1` or the name matches. The caller's database, `NOCOUNT`, and `XACT_ABORT` are restored.

## Tests

See [tests/README.md](tests/README.md). `tests/run.sh` runs the procedure against SQL Server 2017 in Docker.
