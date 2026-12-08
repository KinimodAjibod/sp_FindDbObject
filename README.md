# sp_FindDbObject

SQL Server stored procedure that finds objects, columns, module text, SQL Agent jobs, and principals.

Version 2.0.0. The minimum engine is SQL Server 2017 (compatibility level 140). Install the script in a database at compatibility level 130 or higher; `master` on SQL Server 2017 is already 140.

```sql
EXEC dbo.sp_FindDbObject
    @search_text = N'Customer',
    @database_list = N'AdventureWorks';

EXEC dbo.sp_FindDbObject @help = 1;
```

`@search_text` is a literal substring. `%`, `_`, `[`, and `\` match those characters; do not add your own wildcards.

Leave `@search_method` unset when you want the procedure to choose the scope:

- `@search_data_type = N'smallmoney'` returns columns, parameters, and return values of that type, and nothing else.
- `@search_object_type = N'U'` returns tables and nothing else.
- `@search_text` alone searches objects, jobs, and columns.
- No search text and no type filter raises an error instead of listing every object. Pass `@search_method` to list one category, or `@help = 1`.

An explicit `@search_method` searches that category. `@search_data_type` still adds the columns, parameters, and return values of that type. `@search_object_type` requires a method that returns that object type.

## Parameters

| Parameter | Purpose |
| --- | --- |
| `@search_text` | Literal substring. Matched against names and, for modules, definitions. Deprecated alias: `@search_value`. |
| `@search_method` | What to search. NULL lets a type filter choose the scope. Deprecated alias: `@search_metod`. |
| `@search_object_type` | Object type filter. Codes (`U`, `V`, `P`, `FN`, ...) or names (`table`, `view`, `function`, `trigger`, `index`). Deprecated alias: `@search_object_data_type`. |
| `@search_data_type` | Data type of columns, parameters, and return values: `int`, `smallmoney`, `nvarchar(50)`, `decimal(10,2)`, or a user-defined type. Deprecated alias: `@search_column_data_type`. |
| `@database_list` | Comma or semicolon separated database list. NULL searches every online database except `tempdb`. Deprecated alias: `@search_database`. |
| `@include_system` | `1` includes shipped objects and fixed principals. Default `0`. A name search can still match a system object. |
| `@help` | `1` returns help and does not search. |

When both a current name and its deprecated alias are passed, the current name is used. `@search_metod` is the old misspelling of `@search_method`.

Methods: `all`, `object`, `column`, `job`, `user`, `permission`, `schema`, `index`, `statistic`, `type`, `constraint`, `trigger`, `xml_schema`, `assembly`, `partition`, `fulltext`, `broker`.

`object` covers tables, views, procedures, functions, DML triggers, database DDL triggers, synonyms, sequences, alias and table types, constraints, schemas, indexes, statistics, XML schema collections, assemblies, partition functions and schemes, full-text catalogs and indexes, Service Broker objects, plan guides, and text in modules, check constraints, and defaults. Server DDL triggers are included when `@database_list` is NULL or includes `master`. Agent jobs live in `msdb` and are searched whenever the job method is requested, including a name search that omits `@search_method`.

## Result

One result set. The first column, `result_kind`, is a short stable key for the row:

`TABLE`, `VIEW`, `PROCEDURE`, `FUNCTION`, `TRIGGER`, `SYNONYM`, `SEQUENCE`, `TYPE`, `SCHEMA`, `INDEX`, `CONSTRAINT`, `STATISTIC`, `XML_SCHEMA`, `ASSEMBLY`, `PARTITION`, `FULLTEXT`, `BROKER`, `PLAN_GUIDE`, `RULE`, `COLUMN`, `PARAMETER`, `JOB`, `USER`, `ROLE`, `PERMISSION`.

The remaining columns are `database_name`, `schema_name`, `object_name`, `object_type`, `type_code`, `parent_schema`, `parent_name`, `parent_kind`, `detail`, `match_on`, `definition`.

`parent_kind` uses the same words as `result_kind` and names the owner. A column of a user table is `result_kind` `COLUMN`, `type_code` `TABLE_COLUMN`, and `parent_kind` `TABLE`. A column of a view, table type, or table-valued function is `VIEW_COLUMN` / `TABLE_TYPE_COLUMN` / `FUNCTION_COLUMN`, with `parent_kind` `VIEW`, `TYPE`, or `FUNCTION`. A routine parameter is `result_kind` `PARAMETER` and `type_code` `INPUT_PARAMETER`, `OUTPUT_PARAMETER`, or `RETURN_VALUE`, with the parameter name, the owning procedure or function, and `parent_kind` `PROCEDURE` or `FUNCTION`.

`type_code` is otherwise more specific than `result_kind` (`USER_TABLE`, `CHECK_CONSTRAINT`, `SQL_USER`). `match_on` is `name`, `definition`, `data_type`, `catalog`, `command`, `step_name`, `securable`, `permission`, or `parent`. Server principals and server DDL triggers have a NULL `database_name`. Jobs use `msdb`. Reading module text requires `VIEW DEFINITION`.

## Changes from 1.x

Version 1 returned a different result set for each method, built SQL with `EXEC (@sql)`, read `sys.sysobjects` and `sys.syscomments`, and left `@search_column_data_type` unfinished. Version 2 returns one result set, uses `sys` catalog views, runs dynamic SQL through `sp_executesql` with `QUOTENAME` around database names, and applies the column type filter including length, precision, and scale. Unknown methods and object types raise an error. Shipped objects are omitted unless `@include_system = 1` or the name matches. The caller's database, `NOCOUNT`, and `XACT_ABORT` are restored.

## Tests

See [tests/README.md](tests/README.md). `tests/run.sh` runs the procedure against SQL Server 2017 in Docker.
