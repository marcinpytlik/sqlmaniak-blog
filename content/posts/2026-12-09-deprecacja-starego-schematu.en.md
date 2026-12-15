---
title: "How to Prove That Nobody Uses the Old Schema Anymore"
date: 2026-12-09T08:00:00+01:00
slug: proving-old-schema-is-unused
description: "A practical approach to deprecating an old table, column, or view before the Contract phase."
category: "Relational Renaissance"
tags:
  - SQL Server
  - schema evolution
  - deprecation
  - Extended Events
  - database DevOps
draft: false
---

# How to Prove That Nobody Uses the Old Schema Anymore

The riskiest moment of a migration is not always at the beginning.

Often, it is when an old object is removed.

## “The application no longer uses it” is not enough

The old schema may still be used by:

- reports,
- ETL,
- manually run scripts,
- integrations,
- BI tools,
- SQL Agent jobs,
- older application versions.

## Static dependencies

```sql
SELECT
    OBJECT_SCHEMA_NAME(referencing_id) AS SchemaName,
    OBJECT_NAME(referencing_id) AS ObjectName,
    referenced_entity_name
FROM sys.sql_expression_dependencies
WHERE referenced_entity_name = N'LegacyOrders';
```

This is a good starting point, but it will not detect dynamic SQL or queries originating outside the database.

## Telemetry of actual usage

Extended Events can help capture queries containing the old object's name.

An example of the filtering idea:

```text
sql_text LIKE '%LegacyOrders%'
```

This is not a perfect dependency parser, but it helps gather evidence from production traffic.

## Deprecation period

It is useful to define an explicit period:

1. mark the object as legacy,
2. monitor usage,
3. contact the owners of consuming systems,
4. set a retirement date,
5. enter the Contract phase.

## Rename as an alarm?

Sometimes, during a controlled maintenance window, you can rename the object or revoke access to expose hidden consumers.

This is risky and requires a rapid rollback plan.

## Summary

Do not remove an old schema merely because you think it is unused.

Remove it when you have observable evidence that it is no longer part of the system.