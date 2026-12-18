---
title: "Rollback nach einer Datenmigration: Wenn das Zurücksetzen des Codes nicht mehr ausreicht"
date: 2026-12-16T08:00:00+01:00
slug: "rollback-nach-datenmigration"
description: "Wie man einen Rollback bei Schemaänderungen plant, wenn das neue Datenmodell nicht mehr vollständig im alten Modell abgebildet werden kann."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - Rollback
  - Schema-Evolution
  - Datenmigration
  - Datenbank-DevOps
draft: false
---

# Rollback nach einer Datenmigration: Wenn das Zurücksetzen des Codes nicht mehr ausreicht

Ein Rollback der Anwendung ist nur dann einfach, wenn die Daten weiterhin zum alten Modell passen.

Sobald sich die Bedeutung der Daten ändert, kann ein **Point of no Return** entstehen.

## Beispiel

Das alte Modell speichert eine einzige Adresse pro Kunde.

Im neuen Modell lassen sich beliebig viele Adressen speichern.

Nachdem drei Adressen angelegt wurden, lässt sich nicht automatisch entscheiden, welche davon wieder in die alte Spalte übernommen werden soll.

## Drei Arten des Rollbacks

### 1. Code-Rollback

Die neue Anwendungsversion wird zurückgenommen, die Daten bleiben jedoch kompatibel.

### 2. Traffic-Rollback

Der Datenverkehr wird über ein Feature Flag oder das Routing wieder auf den alten Pfad gelenkt.

### 3. Daten-Rollback

Hierfür muss das neue Datenmodell wieder in das alte transformiert werden.

Das ist die schwierigste Variante.

## Definiere den Point of no Return

Lege vor dem Deployment fest, ab welchem Ereignis ein automatischer Rollback nicht mehr sicher ist.

Das kann beispielsweise sein:

- der erste Schreibvorgang mit einem von V1 nicht unterstützten Wert,
- das Entfernen der alten Spalte,
- eine Migration von Schlüsseln,
- die Aktivierung eines neuen Geschäftsprozesses.

## Forward Fix

Nach dem Point of no Return kann es sicherer sein, die neue Version zu korrigieren, statt die Daten zurückzusetzen.

Dies sollte bewusst im Runbook vorgesehen werden.

## Was sollte vor der Änderung dokumentiert werden?

- das Vorgehen für einen Code-Rollback,
- das Vorgehen für einen Traffic-Rollback,
- ob ein Daten-Rollback möglich ist,
- die maximale Frist für die Entscheidung,
- erforderliche Backups und Checkpoints,
- die für die Entscheidung verantwortliche Person.

## Fazit

Rollback ist kein einzelner Knopf.

Je stärker das neue Modell die Bedeutung der Daten verändert, desto wichtiger ist eine ausdrücklich festgelegte Grenze zwischen Rollback und Forward Fix.
