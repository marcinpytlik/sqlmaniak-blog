---
title: "CHECK Constraint as a Migration Stage, Not a One-Time Barrier"
date: 2026-12-02T08:00:00+01:00
slug: "check-constraint-gradual-rollout"
description: "How to introduce new data validation rules gradually with a CHECK constraint without surprising the legacy application."
category: "Relational Renaissance"
tags:
  - SQL Server
  - CHECK constraint
  - schema evolution
  - data quality
  - deployment
draft: false
---

# CHECK Constraint as a Migration Stage, Not a One-Time Barrier

A new business rule often first appears in application code.

But if it must always hold, it is worth eventually enforcing it in the database as well.

## Example

`DiscountPercent` must be between 0 and 100.

```sql
SELECT *
FROM dbo.OrderDiscount
WHERE DiscountPercent < 0
   OR DiscountPercent > 100;
```

Check the existing data first.

## Then fix the data producers

Do not add the constraint while an active version of the application still writes values that violate it.

Deploy code that complies with the new rule first.

## Adding the constraint

```sql
ALTER TABLE dbo.OrderDiscount WITH CHECK
ADD CONSTRAINT CK_OrderDiscount_Percent
CHECK (DiscountPercent BETWEEN 0 AND 100);
```

## NULL is a separate decision

`CHECK (DiscountPercent BETWEEN 0 AND 100)` does not automatically imply `NOT NULL`.

If a value must be provided, that requires a separate stage.

## Monitoring before the constraint

During the transition, measure the number of records that violate the future rule.

This tells you whether the applications are actually ready.

## Do not spring a constraint on production

A constraint should formalize a rule that is already true in the running system.

## Summary

The best time to add a constraint is when the data and applications already behave as though it exists.