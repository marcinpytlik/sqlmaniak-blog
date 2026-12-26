---
title: "Idempotent data migration: a script you can run a second time"
date: 2026-12-23T08:00:00+01:00
slug: "idempotent-data-migration"
description: "How to design data migrations so they can be safely resumed after an error, restart or process interruption."
category: "Relational Renaissance"
tags:
  - SQL Server
  - idempotency
  - data migration
  - schema evolution
  - database DevOps
draft: false
---

# Idempotent data migration: a script you can run a second time

A long-running migration will sooner or later be interrupted.

Network issues, failover, timeout, process restart — the reason matters less than the answer to this question:

> Can I run the process again?

## The wrong approach

```sql
INSERT dbo.CustomerAddress (...)
SELECT ...
FROM dbo.Customer;
```

Running it a second time may create duplicates.

## The idempotent approach

```sql
INSERT dbo.CustomerAddress
(
    CustomerId, AddressType, AddressLine1
)
SELECT
    c.CustomerId, 'PRIMARY', c.AddressLine1
FROM dbo.Customer AS c
WHERE NOT EXISTS
(
    SELECT 1
    FROM dbo.CustomerAddress AS a
    WHERE a.CustomerId = c.CustomerId
      AND a.AddressType = 'PRIMARY'
);
```

## Checkpoint

When migrating in batches, record your progress.

```sql
CREATE TABLE migration.Progress
(
    MigrationName sysname NOT NULL PRIMARY KEY,
    LastKey bigint NULL,
    UpdatedAt datetime2(0) NOT NULL
);
```

## One transaction per batch

You do not need to wrap the entire migration in a single transaction lasting several hours.

Small transactions:

- limit transaction log usage,
- shorten rollback time,
- make restarting easier,
- reduce lock duration.

## Reconciliation

Idempotency does not eliminate the need for validation.

After each stage, compare:

- record counts,
- checksums where appropriate,
- missing keys,
- duplicates,
- conversion errors.

## Summary

A good migration script assumes that it will be interrupted.

The safest migration is one that can be resumed without guessing what has already happened.
