---
title: "Foreign keys without surprises: safely adding relationships to existing data"
date: 2026-11-25T08:00:00+01:00
slug: "foreign-key-safe-rollout"
description: "How to add a foreign key to an existing data model: detect orphaned rows first, then enforce referential integrity."
category: "Relational Renaissance"
tags:
  - SQL Server
  - foreign key
  - schema evolution
  - data quality
  - database DevOps
draft: false
---

# Foreign keys without surprises: safely adding relationships to existing data

Adding a foreign key to an empty table is straightforward.

In an existing system, you first need to verify that the data already satisfies the new rule.

## Find orphaned rows

```sql
SELECT c.CustomerId
FROM dbo.Orders AS c
LEFT JOIN dbo.Customers AS p
    ON p.CustomerId = c.CustomerId
WHERE p.CustomerId IS NULL;
```

If this query returns any rows, the constraint will not repair the data for us.

## Fix the data first

Determine what the orphaned records represent:

- a historical error,
- deleted parent records,
- a missing backfill,
- a legitimate business case.

## Add the constraint

```sql
ALTER TABLE dbo.Orders WITH CHECK
ADD CONSTRAINT FK_Orders_Customers
FOREIGN KEY (CustomerId)
REFERENCES dbo.Customers(CustomerId);
```

`WITH CHECK` validates the existing data.

## Untrusted constraints

A constraint created with `WITH NOCHECK` can exist without being trusted by the database engine.

Check its status:

```sql
SELECT
    name,
    is_disabled,
    is_not_trusted
FROM sys.foreign_keys
WHERE parent_object_id = OBJECT_ID(N'dbo.Orders');
```

## Validate later

If the migration needs a transitional stage, clean up the data first and then execute:

```sql
ALTER TABLE dbo.Orders WITH CHECK
CHECK CONSTRAINT FK_Orders_Customers;
```

## Performance

The child-side column should generally have an appropriate index, especially when joins are frequent or parent rows are deleted.

## Summary

A foreign key is more than a model declaration. It is evidence that the existing data satisfies the relationship.

Data quality first, enforcement second.
