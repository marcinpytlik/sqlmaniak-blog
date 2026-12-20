---
title: "Feature Flags for Schema Changes: Controlled Switching to a New Data Model"
date: 2026-09-23T00:01:00+02:00
slug: "feature-flag-schema-change"
description: "How to use feature flags during schema migrations and gradually switch reads and writes."
category: "Relational Renaissance"
tags:
  - SQL Server
  - feature flags
  - schema evolution
  - deployment
  - data migration
draft: false
---

# Feature Flags for Schema Changes: Controlled Switching to a New Data Model

A schema change and a feature rollout do not have to happen at the same time.

We can add a new table first, deploy the code, and only later enable the new model for a portion of the traffic. **Feature flags** help us do this.

A flag can control:

- reading from the old or new model,
- writing to one or two structures,
- enabling a new feature for selected users,
- gradually increasing the share of traffic,
- quickly disabling the new path without redeploying code.

> A feature flag separates the moment code is deployed from the moment new behavior is activated.

## Example scenario

An application is migrating from the `Customers.AddressText` column to the `CustomerAddresses` table.

We can define three flags:

```text
UseNewAddressRead
UseNewAddressWrite
EnableAddressV2
```

Each controls a different stage.

## Separate decisions, not one flag

A single `NewAddressModel` flag may be too broad. Reads and writes carry different risks.

A better sequence is:

1. start writing to the new model in the background,
2. continue reading from the old model,
3. compare the results of both reads,
4. switch a small group of users,
5. increase the share,
6. disable writes to the old model,
7. remove the flags once the migration is complete.

## Where should flags be stored?

Possible locations include:

- a feature flag management system,
- application configuration,
- a database table,
- environment variables.

A simple table:

```sql
CREATE TABLE config.FeatureFlags
(
    FeatureName  sysname NOT NULL,
    IsEnabled    bit NOT NULL,
    Percentage   tinyint NULL,
    UpdatedAt    datetime2(0) NOT NULL,
    UpdatedBy    sysname NOT NULL,

    CONSTRAINT PK_FeatureFlags
        PRIMARY KEY (FeatureName),

    CONSTRAINT CK_FeatureFlags_Percentage
        CHECK (Percentage BETWEEN 0 AND 100)
);
```

The application should not query this table before every operation without caching. We must also account for delays in propagating changes.

## Read flag

The code can choose the data source:

```text
if UseNewAddressRead:
    read CustomerAddresses
else:
    read Customers.AddressText
```

A better option during testing is a **shadow read**:

1. the user receives a result from the old model,
2. the application also reads from the new model,
3. it compares the results,
4. it records differences in telemetry.

The user experiences no change, while the team gathers evidence that the models agree.

## Write flag

Possible modes:

```text
LegacyOnly
DualWrite
NewOnly
```

This is clearer than several independent Boolean values that might produce an invalid combination.

The mode can be stored in the database:

```sql
CREATE TABLE config.AddressWriteMode
(
    Mode varchar(20) NOT NULL,

    CONSTRAINT CK_AddressWriteMode
        CHECK (Mode IN ('LegacyOnly', 'DualWrite', 'NewOnly'))
);
```

The key is to ensure that the mode does not change halfway through a transaction and that every application instance interprets it consistently.

## Gradual rollout

The new model can be enabled for:

- employees,
- test tenants,
- a specific region,
- selected customers,
- a defined percentage of traffic.

Assignment must be stable. The same customer should not randomly switch between V1 and V2 on every request.

We can use a hash of the identifier:

```text
hash(CustomerId) % 100 < Percentage
```

This keeps the user cohort stable at a given percentage.

## The database must remain compatible

A feature flag does not replace proper schema design.

If disabling the flag is supposed to restore the old path, the old model must still contain the data required to operate. Once information that only V2 can represent has been written, rolling back the flag may no longer be possible.

A flag can disable code, but it does not automatically roll back data.

## Monitoring

Every activation should be linked to metrics:

- number of V1 and V2 operations,
- errors on each path,
- differences found by shadow reads,
- response time,
- number of inconsistent records,
- deadlocks and blocking,
- backlog of pending migrations,
- usage of the old model.

Example discrepancy table:

```sql
CREATE TABLE audit.AddressReadDifferences
(
    DifferenceId bigint IDENTITY(1,1) NOT NULL,
    CustomerId   int NOT NULL,
    LegacyValue  nvarchar(500) NULL,
    NewValue     nvarchar(500) NULL,
    DetectedAt   datetime2(0) NOT NULL,

    CONSTRAINT PK_AddressReadDifferences
        PRIMARY KEY (DifferenceId)
);
```

## Emergency shutdown

A flag should allow the new path to be stopped quickly. But we must define exactly what disabling it means:

- only reads return to V1,
- writes continue going to V2,
- both directions stop,
- a queue must be drained,
- V2 data must be synchronized back.

Without such a definition, a “kill switch” can introduce even greater inconsistency.

## Technical debt from flags

Temporary flags should be removed.

Every flag left behind:

- increases the number of code paths,
- complicates testing,
- makes troubleshooting harder,
- can lead to combinations nobody anticipated.

A good practice is to record for each flag:

- its owner,
- its purpose,
- its creation date,
- its removal condition,
- its maximum lifetime.

## When should we use this approach?

Feature flags work well when:

- we want to increase traffic gradually,
- new code can be deployed while inactive,
- we need to disable a feature quickly,
- we want to perform shadow reads,
- the migration spans multiple application instances.

## When should we be careful?

- the old model cannot represent new data,
- writes are distributed across systems,
- flags are not propagated consistently,
- comparative monitoring is missing,
- the team does not remove flags after migration.

## Summary

A feature flag lets us control the pace of a transition to a new schema. It does not change the fundamentals:

- the schema must remain compatible,
- data must be migrated,
- writes must remain consistent,
- results must be compared,
- the old model must eventually be removed.

A flag is not a migration plan. It is a tool for executing that plan gradually, without redeploying the application.
