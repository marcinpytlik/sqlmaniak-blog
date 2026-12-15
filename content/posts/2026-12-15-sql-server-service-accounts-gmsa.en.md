---
title: "SQL Server Service Accounts — Domain Accounts, gMSA, and Least Privilege"
date: 2026-12-15T08:00:00+01:00
slug: sql-server-service-accounts-gmsa-en
description: "How to approach SQL Server service accounts, separating Engine and Agent, gMSA, SPNs, and least privilege."
tags: [SQLServer, Security, gMSA, ServiceAccounts, DBA]
categories: [SQL Server]
draft: false
---

A SQL Server service account is more than an entry in `services.msc`.

It affects authentication, access to network resources, SPNs, and the security of the entire instance.

## Separate Engine and Agent

Where possible, use separate accounts for the SQL Server Database Engine and SQL Server Agent.

## Why gMSA?

A Group Managed Service Account lets you use a domain account without manually managing its password.

This reduces problems with expired passwords, manual rotation, and storing passwords in documentation.

## Check the service account

```sql
SELECT
    servicename,
    service_account,
    startup_type_desc,
    status_desc
FROM sys.dm_server_services;
```

## Access to network shares

If SQL Server writes backups to a UNC share, the Database Engine service account must have access to that share.

## SQL Server Agent and Proxy

For PowerShell, CmdExec, or SSIS, you can use a Credential and Proxy to limit the permissions of a particular task.

## SPN

When using Kerberos authentication, check the SQL Server service's SPN. An incorrect or duplicate SPN can cause fallback to NTLM or authentication problems.

## Least privilege

A service account should not be a Domain Admin or local administrator without justification.

## Summary

gMSA simplifies password management, but permissions, SPNs, network access, and separation of responsibilities still need to be designed carefully.