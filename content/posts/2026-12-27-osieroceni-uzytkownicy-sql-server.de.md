---
title: "Verwaiste Benutzer in SQL Server – von sp_change_users_login zur Login-Migration ohne Kennwortänderung"
date: 2026-12-27T20:18:00+01:00
draft: true
translationKey: "sql-server-orphaned-users"
slug: "sql-server-verwaiste-benutzer"
description: "Warum RESTORE keine Logins überträgt, wie sich unterschiedliche SIDs diagnostizieren lassen und wie ein SQL-Login von SQL Server 2016 nach 2022 ohne Kenntnis des Kennworts migriert werden kann."
categories: ["SQL Server"]
tags: ["SQL Server", "SQL Server 2022", "DBA", "Sicherheit", "Migration", "T-SQL"]
---

## Das Backup wurde wiederhergestellt. Warum funktioniert die Anwendung trotzdem nicht?

Stellen wir uns eine Migration von SQL Server 2016 auf SQL Server 2022 vor. RESTORE wird erfolgreich abgeschlossen. Die Datenbank ist online, die Tabellen sind verfügbar, doch die Anwendung kann weiterhin keine Verbindung herstellen. Beispielsweise erscheint Fehler 18456 im Protokoll.

In der Datenbank gibt es einen Benutzer namens `apka`, doch sein Login fehlt auf der Zielinstanz oder es wurde ein Login gleichen Namens mit einer anderen SID erstellt. Der Administrator kennt das in der Anwendungskonfiguration gespeicherte Kennwort nicht. Muss es geändert werden?

Nicht unbedingt. Zunächst sollten wir feststellen, was sich tatsächlich geändert hat.

Dieser Artikel behandelt klassische SQL-Server-Instanzen, insbesondere die Migration 2016 → 2022. Zustandsändernde Befehle sollten zuerst in einer Laborumgebung geprüft und in einem genehmigten Wartungsfenster ausgeführt werden. Die Beispielnamen sind fiktiv.

## 1. Login, Benutzer und SID

| Element | Geltungsbereich | Aufgabe |
|---|---|---|
| Login | Instanz | Authentifizierung und Serverzugriff |
| Benutzer | Datenbank | Datenbankidentität, Rollen und Berechtigungen |
| SID | Sicherheitsbezeichner | Zuordnung zwischen Login und Benutzer |

Die Anwendung authentifiziert sich mit einem Login an der Instanz. Innerhalb der Datenbank erhält sie die Identität des Benutzers mit der entsprechenden SID. Die Namen können unterschiedlich sein. Das Backup einer Benutzerdatenbank enthält ihre Datenbankbenutzer und Berechtigungen, überträgt jedoch keine Instanz-Logins und deren Kennworthashes aus `master`.

**Identische Login-Namen bedeuten nicht identische Identitäten.** Wird ein Login ohne Beibehaltung seiner SID neu erstellt, kann der Benutzer selbst bei identischem Kennwort verwaist bleiben.

## 2. Diagnose: zuerst die SID, dann der Name

Ich führe diese Abfrage in der wiederhergestellten Datenbank mit einem Administratorkonto aus, das vollständige Sicht auf die Login-Metadaten hat. Ein leeres Ergebnis bedeutet, dass keine verwaisten gewöhnlichen SQL-Benutzer dieses Typs erkannt wurden; es ist kein Nachweis dafür, dass alle Verbindungen funktionieren.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS UserSID,
       dp.authentication_type_desc
FROM sys.database_principals AS dp
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
  (
      SELECT 1
      FROM sys.server_principals AS sp
      WHERE sp.sid = dp.sid
        AND sp.type = 'S'
  );
```

Der Filter erfasst SQL-Benutzer mit Authentifizierung durch die Instanz. Er schließt `dbo`, `guest`, `INFORMATION_SCHEMA`, `sys`, enthaltene Benutzer (Contained Users), Benutzer WITHOUT LOGIN sowie Windows-Identitäten aus. Bei eingeschränkter Metadatensichtbarkeit kann ein vorhandenes Login fälschlich als fehlend erscheinen.

Anschließend prüfe ich auf der Zielinstanz den erwarteten Login-Namen und die SID des Benutzers. Dafür setze ich die tatsächliche, in der vorherigen Abfrage ermittelte SID ein. Es handelt sich nicht um einen Kennworthash.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';
DECLARE @UserSID varbinary(85) = NULL; -- Fill in the SID from the database.

IF @UserSID IS NULL
    THROW 50001, 'Provide the database user SID.', 1;

SELECT name, type_desc, sid, is_disabled,
       default_database_name, default_language_name
FROM sys.server_principals
WHERE name = @LoginName OR sid = @UserSID;
```

Keine Ergebniszeile bedeutet, dass weder Name noch SID gefunden wurden. Ein Login mit dem erwarteten Namen, aber einer anderen SID ist ein zu klärender Konflikt. Ein Login mit korrekter SID unter einem anderen Namen kann bereits richtig zugeordnet sein; die Anwendung benötigt für die Authentifizierung dennoch den richtigen Namen. Wenn dieselbe SID unter einem anderen Namen oder einem unerwarteten Principal-Typ auftaucht, erstelle ich nicht unüberlegt ein zweites Login.

## 3. Die historische Lösung: sp_change_users_login

In älteren Administrationsskripten finden sich häufig zwei Befehle:

```sql
USE [TwojaBaza];
GO
EXEC sys.sp_change_users_login 'Report';
-- Historical example only:
-- EXEC sys.sp_change_users_login 'Auto_Fix', 'apka';
```

`Report` erkennt verwaiste SQL-Benutzer. `Auto_Fix` versucht, den Benutzer einem gleichnamigen Login zuzuordnen. Fehlt das Login, muss für seine Erstellung ein Kennwort angegeben werden. Das bisherige Kennwort lässt sich damit nicht wiederherstellen. Mit der Option `Update_One` konnte ein Benutzer auch einem ausgewählten Login zugeordnet werden.

Die Prozedur ist veraltet. In neuen Runbooks verwende ich Katalogabfragen und `ALTER USER`. `Auto_Fix` führe ich nicht unkontrolliert in Produktionsumgebungen aus.

## 4. Die heutige Reparatur: ALTER USER

Wenn das richtige Login bereits existiert und eindeutig dieselbe Anwendungsidentität repräsentiert, lässt sich die Zuordnung korrigieren:

```sql
USE [TwojaBaza];
GO
ALTER USER [apka] WITH LOGIN = [apka];
```

Der Befehl ändert die SID des Benutzers so, dass sie mit der SID des Logins übereinstimmt. Der vorhandene Benutzer, seine Datenbankrollen und zugewiesenen Berechtigungen bleiben erhalten. Das Kennwort des Logins wird nicht geändert. Wenn derselben SID bereits ein anderer Principal zugeordnet ist, kläre ich zunächst den Konflikt. Benutzer oder Logins sollten nicht automatisch gelöscht werden.

### Vorschläge für Reparaturbefehle erzeugen

Das folgende Skript nimmt keine Änderungen vor. Es erzeugt Befehlsvorschläge für verwaiste Benutzer, zu denen ein aktiviertes SQL-Login mit demselben Namen vorhanden ist, und schließt bereits einem anderen Principal in der Datenbank zugeordnete Logins aus.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       sp.name AS CandidateLogin,
       dp.sid AS UserSID,
       sp.sid AS LoginSID,
       N'ALTER USER ' + QUOTENAME(dp.name)
       + N' WITH LOGIN = ' + QUOTENAME(sp.name) + N';' AS ReviewCommand
FROM sys.database_principals AS dp
JOIN sys.server_principals AS sp
  ON sp.name COLLATE DATABASE_DEFAULT = dp.name
 AND sp.type = 'S'
 AND sp.is_disabled = 0
WHERE dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE'
  AND dp.principal_id > 4
  AND NOT EXISTS
      (SELECT 1 FROM sys.server_principals AS p
       WHERE p.sid = dp.sid AND p.type = 'S')
  AND NOT EXISTS
      (SELECT 1 FROM sys.database_principals AS p
       WHERE p.sid = sp.sid);
```

Der Namensvergleich verwendet die Sortierung (Collation) der Datenbank. Auf Instanzen mit einer anderen Sortierung können mehrere Kandidaten gefunden oder erwartete Kandidaten übersehen werden. Das Skript ist eine Hilfe zur manuellen Prüfung, kein Identitätsnachweis und keine automatische Reparatur. Jede Zuordnung bestätige ich einzeln mit dem Verantwortlichen für die Anwendung.

## 5. Fehlendes Login, unbekanntes Kennwort: Migration mit SID und Hash

Wenn die Quellinstanz noch verfügbar ist, kann ein berechtigter DBA ein vorhandenes SQL-Login übertragen, ohne das Klartextkennwort zu lesen. SQL Server 2016 und 2022 verwenden ein unterstütztes Format mit gesalzenem SHA-512-Hash. Bei anderen Versionskombinationen ist die Formatkompatibilität zu prüfen; SQL Server 2025 führt PBKDF ein, daher darf keine Rückwärtskompatibilität angenommen werden.

Microsoft dokumentiert in KB 918992 ein unterstütztes Verfahren, einschließlich des Generators `sp_help_revlogin`. Dies ist keine integrierte Prozedur, sondern ein in der Dokumentation bereitgestelltes Skript. Hier folgt eine enger gefasste Variante für **ein einzelnes, genehmigtes Anwendungs-Login**.

### Schritt A. Auf der Quelle

Ich bestätige, dass die SID des Quell-Logins mit dem Benutzer in der wiederhergestellten Datenbank übereinstimmt. Zum Lesen des Hashes sind entsprechende Berechtigungen erforderlich (unter SQL Server 2016 unter anderem CONTROL SERVER; unter SQL Server 2022 VIEW ANY CRYPTOGRAPHICALLY SECURED DEFINITION beziehungsweise ein entsprechend privilegierter Kontext). Diese Berechtigungen erteile ich nicht dem Anwendungskonto.

Das Skript erzeugt vertraulichen Befehlstext und grundlegende Metadaten; die Migration wird nicht ausgeführt. Das Login wird im deaktivierten Zustand vorbereitet, damit Zugriffsbeschränkungen vor der Aktivierung wiederhergestellt werden können. Das integrierte Login `sa` ist ausgeschlossen.

```sql
USE [master];
GO
DECLARE @LoginName sysname = N'apka';

IF NOT EXISTS
(
    SELECT 1
    FROM sys.sql_logins
    WHERE name = @LoginName
      AND principal_id > 1
      AND password_hash IS NOT NULL
)
    THROW 50002, 'Login or password hash is unavailable.', 1;

SELECT name AS SourceLogin,
       sid AS SourceSID,
       default_database_name,
       default_language_name,
       is_disabled,
       is_policy_checked,
       is_expiration_checked,
       LOGINPROPERTY(name, 'IsLocked') AS IsLocked,
       LOGINPROPERTY(name, 'IsExpired') AS IsExpired,
       N'CREATE LOGIN ' + QUOTENAME(name)
       + N' WITH PASSWORD = '
       + CONVERT(nvarchar(max), password_hash, 1) + N' HASHED'
       + N', SID = ' + CONVERT(nvarchar(max), sid, 1)
       + N', DEFAULT_DATABASE = [master]'
       + N', CHECK_POLICY = '
       + CASE WHEN is_policy_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N', CHECK_EXPIRATION = '
       + CASE WHEN is_expiration_checked = 1 THEN N'ON' ELSE N'OFF' END
       + N';'
       + N' ALTER LOGIN ' + QUOTENAME(name) + N' DISABLE;'
       AS RestrictedMigrationScript
FROM sys.sql_logins
WHERE name = @LoginName
  AND principal_id > 1
  AND password_hash IS NOT NULL;
```

**Das Ergebnis enthält einen vertraulichen Kennworthash.** Ich kopiere ihn nicht in ein Ticket, eine E-Mail, ein öffentliches Repository oder Schulungsmaterial. Die Übertragung erfolgt ausschließlich über einen genehmigten, geschützten Kanal mit begrenztem Zugriff und begrenzter Aufbewahrung.

### Schritt B. Auf dem Ziel

Ich prüfe erneut Namens- und SID-Konflikte auf der Zielinstanz (Abfrage aus Abschnitt 2, nachdem die Übereinstimmung der Quell-SID mit dem Datenbankbenutzer bestätigt wurde). Fehlt das Login und ist seine Identität eindeutig geprüft, führe ich den generierten Befehl in einem kontrollierten Wartungsfenster auf dem Ziel aus. Das folgende Beispiel enthält nur Platzhalter und ist in dieser Form nicht ausführbar.

```sql
-- Illustrative syntax only. The hex values are placeholders.
CREATE LOGIN [apka]
WITH PASSWORD = 0x... HASHED,
     SID = 0x...,
     DEFAULT_DATABASE = [master],
     CHECK_POLICY = ON,
     CHECK_EXPIRATION = OFF;
ALTER LOGIN [apka] DISABLE;
```

CREATE und DISABLE führe ich in einer kontrollierten Transaktion mit Fehlerbehandlung und Rollback aus, damit kein ungeprüftes aktives Login zurückbleibt. Die Standarddatenbank `master` ermöglicht die Vorbereitung, selbst bevor die Zieldatenbank verfügbar ist. Danach stelle ich die vereinbarte Standarddatenbank, Sprache, Serverrollen und Instanzberechtigungen einschließlich eines möglichen DENY CONNECT SQL wieder her. Übermäßige Rechte werden nicht übernommen.

Ein Hash stellt weder den vollständigen Kennwortverlauf noch den Sperrstatus, das Ablaufdatum, die Verpflichtung zur Kennwortänderung, die Zuordnung von Credentials oder Serverberechtigungen wieder her. Ist das Quell-Login deaktiviert, gesperrt, abgelaufen oder vom Zugriff ausgeschlossen, aktiviere ich es nicht als Nebeneffekt der Migration. Andernfalls bedarf die Aktivierung nach der Prüfung einer Freigabe. Bei übereinstimmender SID ist kein zusätzliches ALTER USER erforderlich.

## 6. Was tun, wenn das Login bereits existiert?

| Situation auf dem Ziel | Vorgehen |
|---|---|
| Weder Name noch SID vorhanden | Genehmigtes Login mit Hash und SID migrieren |
| SID stimmt überein, Name unterscheidet sich | Zuordnung und von der Anwendung verwendeten Namen bestätigen |
| Name stimmt überein, SID unterscheidet sich | Identität und Abhängigkeiten prüfen; ALTER USER erwägen |
| SID stimmt überein, Authentifizierung schlägt fehl | Kennwort, Login-Status, Authentifizierungsmodus und Protokoll prüfen |
| Keine Quelle oder geschützte Kopie des Hashes verfügbar | Neues Kennwort vereinbaren und Anwendungskonfiguration ändern |

Ich führe DROP LOGIN nicht allein zur Behebung eines Namenskonflikts aus. Das Login kann von anderen Datenbanken oder SQL-Agent-Aufträgen verwendet werden, Serverberechtigungen besitzen oder Eigentümer von Objekten sein. Eine Kennwortänderung könnte andere Anwendungen unterbrechen.

## 7. Überprüfung: eine Zuordnung ist kein Anmeldetest

Nach den Änderungen überprüfe ich den Benutzerstatus in der wiederhergestellten Datenbank.

```sql
USE [TwojaBaza];
GO

SELECT dp.name AS DatabaseUser,
       dp.sid AS DatabaseSID,
       sp.name AS ServerLogin,
       sp.sid AS ServerSID,
       sp.is_disabled,
       CASE
         WHEN sp.sid IS NULL THEN 'ORPHANED'
         WHEN sp.is_disabled = 1 THEN 'LOGIN_DISABLED'
         ELSE 'SID_OK'
       END AS MappingStatus
FROM sys.database_principals AS dp
LEFT JOIN sys.server_principals AS sp
    ON dp.sid = sp.sid AND sp.type = 'S'
WHERE dp.name = N'apka'
  AND dp.type = 'S'
  AND dp.authentication_type_desc = 'INSTANCE';
```

Keine Ergebniszeile bedeutet, dass der erwartete gewöhnliche SQL-Benutzer nicht gefunden wurde. `ORPHANED` zeigt an, dass das entsprechende Login fehlt. `LOGIN_DISABLED` bestätigt eine vorhandene Zuordnung zu einem deaktivierten Login. `SID_OK` bestätigt lediglich die SID-Übereinstimmung und das Fehlen des Deaktivierungsflags.

Der abschließende Test erfordert eine tatsächliche, neue Anwendungsverbindung mit genehmigten Anmeldedaten (keine Wiederverwendung einer bestehenden Pool-Verbindung). In dieser autorisierten Sitzung lässt sich der Kontext prüfen:

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS CurrentLogin,
       USER_NAME() AS DatabaseUser,
       DB_NAME() AS CurrentDatabase;
```

Zusätzlich prüfe ich eine repräsentative fachliche Operation mit den minimal erforderlichen Berechtigungen. Tritt Fehler 18456 auf, analysiere ich dessen Status im SQL Server Error Log und prüfe unter anderem den gemischten Authentifizierungsmodus, das Kennwort, den Login-Status, CONNECT SQL und die Verfügbarkeit der Standarddatenbank. Nicht jeder Fehler 18456 wird durch einen verwaisten Benutzer verursacht. EXECUTE AS LOGIN kann zur Prüfung der Autorisierung beitragen, bestätigt aber weder ein korrektes Kennwort noch eine tatsächliche Authentifizierung.

## 8. Windows-Konten und HA-Umgebungen

Für Windows-Identitäten gibt es keinen SQL-Kennworthash zu migrieren. Für dieselbe Domänenidentität kann ein Login wie folgt angelegt werden:

```sql
CREATE LOGIN [DOMENA\apka] FROM WINDOWS;
```

Ich prüfe die SID und die Gruppenmitgliedschaften. Der Wechsel in eine andere Domäne erfordert einen Plan zur Identitätszuordnung. Contained Users folgen einem anderen Verfahren und werden vom Generator nicht erfasst.

In Always On Availability Groups sind Logins Objekte auf Instanzebene und müssen auf jeder Replik vorbereitet werden, auf der sich die Anwendung nach einem Failover authentifizieren soll. Bei einer SQL Server FCI führen die Knoten dieselbe Instanz mit ihren Systemdatenbanken aus; wir erstellen nicht auf jedem FCI-Knoten einen separaten Satz von Logins. Das Verschieben einer Datenbank in eine andere FCI-Instanz erfordert weiterhin die Überprüfung der Logins.

## 9. DBA-Checkliste

- [ ] Benutzer und Logins identifizieren; SIDs und Authentifizierungstypen prüfen.
- [ ] Feststellen, ob eine Zuordnungsreparatur oder eine Login-Migration notwendig ist.
- [ ] Namens- und SID-Konflikte sowie Abhängigkeiten anderer Datenbanken und SQL Agent prüfen.
- [ ] Genehmigte Logins mit SID und Hash übertragen, ohne Hashes offenzulegen.
- [ ] Geeignete Zugriffsbeschränkungen, Rollen, Berechtigungen und Standardeinstellungen wiederherstellen.
- [ ] Erforderliche ALTER USER-Befehle und die Aktivierung von Logins genehmigen.
- [ ] Tatsächliche Anwendungsverbindung und repräsentative Operation testen.
- [ ] Gegebenenfalls das Failover-Szenario prüfen.
- [ ] Temporäre Dateien mit Hashes gemäß Sicherheitsrichtlinie schützen oder löschen.

## Fazit

Die Reparatur eines verwaisten Benutzers und die Migration eines Logins sind unterschiedliche Vorgänge. ALTER USER repariert die Zuordnung, stellt aber kein Kennwort wieder her. Wird ein Login mit SID und kompatiblem Hash übertragen, können die bisherigen Anmeldedaten ohne Kenntnis des Klartextkennworts erhalten bleiben, sofern der Zugriff korrekt konfiguriert ist.

**Eine gute SQL-Server-Migration umfasst nicht nur Daten, sondern auch Identitäten und den Zugriff auf Daten.**

## Microsoft-Dokumentation

- [Troubleshoot orphaned users](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/troubleshoot-orphaned-users-sql-server?view=sql-server-ver16)
- [Transfer logins and passwords between instances (KB 918992)](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/security/transfer-logins-passwords-between-instances)
- [sys.sql_logins](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-sql-logins-transact-sql?view=sql-server-ver16)
- [ALTER USER](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-user-transact-sql?view=sql-server-ver16)
- [CREATE LOGIN](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-login-transact-sql?view=sql-server-ver16)
- [sys.sp_change_users_login](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-change-users-login-transact-sql?view=sql-server-ver16)
- [Metadata Visibility Configuration](https://learn.microsoft.com/en-us/sql/relational-databases/security/metadata-visibility-configuration?view=sql-server-ver16)
