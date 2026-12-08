# sp_FindDbObject

Search SQL Server for database objects, columns, SQL Agent jobs, and database principals. The procedure walks every online database the caller can use, except `tempdb`, and returns one result set per requested method.

Supported instances are SQL Server 2017, 2019, and 2022, plus Azure SQL Managed Instance. Azure SQL Database can run the database-scoped searches; server catalogs and SQL Agent are skipped there when those views are absent. Install the procedure in a database whose compatibility level is 130 or higher (`STRING_SPLIT`). The script sets the required `SET` options before `CREATE OR ALTER PROCEDURE`.

It was executed on SQL Server 2017 (CU31) and SQL Server 2022 (CU27), including compatibility levels 130 and 140. Azure SQL Database and Managed Instance were not part of that run.

```sql
EXEC dbo.sp_FindDbObject
    @search_value = N'Customer',
    @search_metod = 'object;column;job;user',
    @search_database = NULL,
    @search_object_data_type = NULL,
    @search_column_data_type = NULL,
    @help = 0;
```

`@search_value` is a `LIKE` fragment. `%`, `_`, and `[` are wildcards. `NULL` lists each selected category instead of filtering by name. A few noisy system rows stay hidden on that list; a search value still matches them. Details are under object search. `@search_metod` accepts `object`, `column`, `job`, and `user`, separated by commas or semicolons. The default is `object;job;column`, which is the same three result sets as before.

## What changed in the metadata

| Previous source | Replacement |
| --- | --- |
| `master.dbo.sysdatabases` | `sys.databases`, limited to databases that are online and pass `HAS_DBACCESS` |
| `sys.sysobjects` (`id`, `xtype`) | `sys.objects` (`object_id`, `type`) joined to `sys.schemas` |
| `sys.syscomments.text` | `sys.sql_modules.definition` for modules, `sys.check_constraints.definition` and `sys.default_constraints.definition` for `CHECK` and `DEFAULT`, plus synonym targets, sequence metadata, plan-guide text, and computed-column expressions |
| `INFORMATION_SCHEMA.COLUMNS` | `sys.columns`, `sys.types`, `sys.objects`, and `sys.schemas` |

`msdb.dbo.sysjobs` and `msdb.dbo.sysjobsteps` are unchanged. They are the supported SQL Agent catalog, not compatibility views. A module is now one row whose `text` column holds the full definition. `sys.syscomments` used to split that text into 4,000-character pieces.

Search text up to the full `nvarchar(2000)` parameter is applied. The previous dynamic SQL passed the value through `QUOTENAME`, which returns `NULL` past 128 characters.

## Object search

`object` returns `DB`, `Schema`, `ObjectName`, `ObjectType`, and `text`. Filter it with `@search_object_data_type`. Codes for `sys.objects.type` use the current catalog, including `ET` (external table) and `SP` (security policy). `EC` (edge constraint) is included for instances that have it, which is SQL Server 2019 and later; on SQL Server 2017 the same query simply returns no edge constraints. Any type added later is returned with `sys.objects.type_desc` instead of being dropped.

| Code | What it finds |
| --- | --- |
| `AF` `C` `D` `EC` `ET` `F` `FN` `FS` `FT` `IF` `IT` `P` `PC` `PG` `PK` `R` `RF` `S` `SN` `SO` `SP` `SQ` `ST` `TA` `TF` `TR` `TT` `U` `UQ` `V` `X` | Rows in `sys.objects`. Table types are shown under the name in `sys.table_types`. |
| `TRD` | Database DDL triggers (`sys.triggers` where the parent is the database), including the module text |
| `IX` | Indexes in `sys.indexes`, with key columns, included columns, and the filter. Heaps, hypothetical indexes, and the index that implements a primary key or unique constraint are omitted because that constraint is already returned. |
| `STAT` | Statistics in `sys.stats` whose name is not also an index name. Auto-created statistics are included only when `@search_value` is not null. |
| `SCH` | Schemas |
| `TYP` | User-defined alias and CLR types. Table types stay under `TT`. |
| `XSC` | XML schema collections, including the schema document |
| `PF` `PS` | Partition functions and partition schemes |
| `ASM` | User assemblies |
| `SSV` `SBC` `SBM` `SBR` `RSB` `SBP` | Service Broker services, contracts, message types, routes, remote service bindings, and conversation priorities. Queues remain `SQ`. |
| `FTC` `FTS` `SPL` | Full-text catalogs, stoplists, and search property lists |
| `CMK` `CEK` `DSC` | Column master keys, column encryption keys, and database-scoped credentials |
| `CER` `ASK` `SYK` | Certificates, asymmetric keys, and symmetric keys. Names that start with `##` are listed only when a search value matches them. |
| `EDS` `EFF` `EXL` | External data sources, file formats, and external libraries, when those catalog views exist |
| `EXG` | External languages (`sys.external_languages.language`). The view was added in SQL Server 2019, so SQL Server 2017 skips it. |
| `DES` | Database event sessions, when `sys.database_event_sessions` exists |
| `LG` `SR` | Logins and server roles (`sys.server_principals`). Names that start with `##` are listed only when a search value matches them. |
| `LNK` | Linked servers |
| `TRS` | Server DDL triggers, with `sys.server_sql_modules.definition` |
| `CRD` | Server credentials |
| `SES` | Server event sessions |

Rows whose `DB` value is `(server)` come from server-scoped catalogs. They are included when `@search_database` is null. Naming databases with `@search_database` limits the search to those databases. On an unfiltered list, indexes and statistics on Microsoft-shipped objects are omitted; a search value still looks through them. Built-in Service Broker contracts, message types, and services under `http://schemas.microsoft.com/`, the `DEFAULT` contract and message type, the `AutoCreatedLocal` route, and the built-in `sys` XML schema collection are treated the same way.

Catalog views that are not present on the instance are skipped. A category that fails in one database is reported with `PRINT` and does not stop the other categories.

## Column, job, and user search

`column` returns `DB`, `Schema`, `TableName`, `ColumnName`, and `DataType`. `DataType` is the system type name, which is what `INFORMATION_SCHEMA.COLUMNS.DATA_TYPE` returned. The search covers user tables, views, inline and multi-statement table-valued functions, and table types. `@search_column_data_type` filters on that system type name (`int`, `nvarchar`, and so on), not a length or precision.

`job` returns `JobName`, `ActiveStatus`, `JobStepName`, and `JobCommand`. A search matches the job name, the step name, or the command. If `msdb.dbo.sysjobs` is missing, or the caller cannot read it, the result set is empty and has the same columns. Jobs are not limited by `@search_database`.

`user` returns database principals and a second result set of their permissions. The permission query uses `sys.server_principals` for `LoginName` when that view exists. On Azure SQL Database the login column is null instead of failing the statement.

## Categories that are not searched

These were left out on purpose:

- Heaps, hypothetical indexes, and the index behind a primary key or unique constraint. The constraint row already carries that name.
- Full-text indexes. They have no name of their own; the table, catalog, and stoplist do.
- SQL Agent alerts, operators, schedules, proxies, and backup devices. The job method already searches jobs and steps.
- Replication publications and articles. That metadata lives in optional distribution databases.
- Availability groups, listeners, resource governor pools, endpoints, and server or database audits. Those are instance configuration rather than objects this procedure is meant to find by name.
- Query Store, the plan cache, and other runtime DMVs.
- Extended properties and sensitivity classifications. They are annotations. Classifications also need a catalog view that SQL Server 2017 does not have.
- Ledger tables as a separate type. On instances that have ledger, the table is still returned as a table. There is no ledger catalog view in SQL Server 2017.
- Cross-database search on Azure SQL Database. The engine rejects `USE` of another database. The procedure searches the databases it can enter and prints the ones it skipped.

## Calling notes

`@help = 1` prints the parameter list from the procedure definition. `@search_metod` cannot be null. A database that is offline, restoring, or invisible to `HAS_DBACCESS` is skipped. `tempdb` is never searched.

```sql
-- Procedures, views, and indexes whose name or definition mentions Customer
EXEC dbo.sp_FindDbObject
    @search_value = N'Customer',
    @search_metod = 'object',
    @search_object_data_type = 'P;V;IX';

-- Integer columns named Id in one database
EXEC dbo.sp_FindDbObject
    @search_value = N'Id',
    @search_metod = 'column',
    @search_column_data_type = 'int',
    @search_database = N'AdventureWorks';
```
