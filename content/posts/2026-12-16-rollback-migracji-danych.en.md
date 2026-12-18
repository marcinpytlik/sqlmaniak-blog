---
title: "Rollback After Data Migration: When Reverting Code Is No Longer Enough"
date: 2026-12-16T08:00:00+01:00
slug: "rollback-after-data-migration"
description: "How to design rollback for schema changes when the new data model can no longer be fully represented by the old one."
category: "Relational Renaissance"
tags:
  - SQL Server
  - rollback
  - schema evolution
  - data migration
  - database DevOps
draft: false
---

# Rollback After Data Migration: When Reverting Code Is No Longer Enough

Rolling back an application is easy only as long as the data still fits the old model.

Once the meaning of the data changes, there may be a **point of no return**.

## Example

The old model stores one address per customer.

The new model allows any number of addresses to be stored.

Once three addresses have been created, there is no automatic answer to which one should be placed back in the old column.

## Three types of rollback

### 1. Code rollback

The new application version is withdrawn, but the data remains compatible.

### 2. Traffic rollback

Traffic returns to the old path through a feature flag or routing.

### 3. Data rollback

This requires transforming the new model back into the old one.

It is the most difficult option.

## Define the point of no return

Before deployment, identify the event after which an automatic rollback is no longer safe.

It might be:

- the first write of a value unsupported by V1,
- removal of the old column,
- migration of keys,
- activation of a new business process.

## Forward fix

After the point of no return, fixing the new version may be safer than reverting the data.

This should be an intentional part of the runbook.

## What should you record before the change?

- how to roll back the code,
- how to roll back traffic,
- whether data rollback is possible,
- the maximum time allowed to make the decision,
- required backups and checkpoints,
- who owns the decision.

## Summary

Rollback is not a single button.

The more the new model changes the meaning of the data, the more you need an explicit boundary between rollback and a forward fix.
