---
title: "Vergib nicht einfach Sysadmin. Entwirf Berechtigungen in SQL Server"
date: 2026-08-14T00:01:00+02:00
slug: "sql-server-berechtigungen-ohne-sysadmin-entwerfen"
description: "Wie man SQL-Server-Berechtigungen nach dem Least-Privilege-Prinzip entwirft, statt bei jedem Zugriffsproblem die Rolle sysadmin zu vergeben."
category: "Freitagsverschiedenes"
tags:
  - SQL Server
  - Sicherheit
  - sysadmin
  - least privilege
  - Berechtigungen
  - SQL Server Agent
draft: false
---

# Vergib nicht einfach Sysadmin. Entwirf Berechtigungen in SQL Server

In SQL Server gibt es eine Rolle, die fast jedes Berechtigungsproblem lösen kann.

`sysadmin`.

Ein Benutzer kann keine Datenbank erstellen?

Vergeben wir `sysadmin`.

Ein Auftrag lässt sich nicht starten?

Vergeben wir `sysadmin`.

Ein Deployment schlägt fehl?

Vergeben wir `sysadmin`.

Technisch verschwindet das Problem häufig. Damit verschwindet jedoch auch ein großer Teil der Kontrolle über die Sicherheit.

`sysadmin` sollte nicht die Antwort auf jede Meldung `permission denied` sein. Es sollte eine bewusste administrative Entscheidung sein.

> `sysadmin` ist keine Lösung für ein Berechtigungsproblem. Sehr oft bedeutet es lediglich, auf den Entwurf von Berechtigungen zu verzichten.

In diesem Artikel zeige ich einen anderen Ansatz: Zunächst werden die tatsächlichen Operationen bestimmt, die das Konto ausführen muss; erst danach wählt man die passenden Rollen und Berechtigungen.

## Das Problem: Ein technisches Konto benötigt „viele Berechtigungen“

Nehmen wir an, wir haben ein Deployment-Konto. Es soll:

* Datenbanken erstellen,
* grundlegende Diagnosen der Instanz durchführen,
* SQL Server Agent-Aufträge erstellen und starten,
* bestimmte administrative Aufgaben ausführen,
* zukünftig Deployments durchführen, beispielsweise in SSISDB,
* aber nicht Administrator der gesamten Instanz sein.

Die einfachste Lösung sieht so aus:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [SQLDeployDemo];
```

Und alles funktioniert.

Das Problem besteht darin, dass das Konto nun wesentlich mehr Möglichkeiten hat, als es tatsächlich benötigt.

Es kann die gesamte Instanz verwalten.

Es kann die Konfiguration ändern.

Es kann Anmeldungen verwalten.

Es kann die Kontrolle über den Zugriff auf Datenbanken übernehmen.

Es kann administrative Operationen ausführen, die mit seiner Aufgabe überhaupt nichts zu tun haben.

Das ist keine Lösung eines Berechtigungsproblems mehr. Das ist eine Umgehung des Sicherheitsmodells.

## Beginne nicht mit der Rolle

Die wichtigste Änderung der Denkweise ist sehr einfach.

Beginne nicht mit der Frage:

> Welche Rolle soll ich dem Benutzer zuweisen?

Beginne mit der Frage:

> Welche Operationen soll dieser Benutzer genau ausführen?

Erst danach ordnest du sie den folgenden Mechanismen zu:

* Serverberechtigungen,
* Serverrollen,
* Datenbankrollen,
* Rollen in `msdb`,
* SQL Server Agent Proxy,
* Berechtigungen in SSISDB,
* benutzerdefinierten Serverrollen.

Das ist der Kern des **Least-Privilege-Prinzips**.

Ein Konto sollte genau die Rechte besitzen, die es für seine Arbeit benötigt.

Nicht weniger.

Nicht mehr.

## Demo ohne Domäne

Um den Mechanismus zu demonstrieren, benötigen wir kein Active Directory.

Eine gewöhnliche SQL-Server-Anmeldung genügt.

```sql
USE [master];
GO

CREATE LOGIN [SQLDeployDemo]
WITH

    PASSWORD = N'SQL-Demo-Only!2026',
    CHECK_POLICY = OFF,
    CHECK_EXPIRATION = OFF
;
GO
```

Prüfen wir, ob das Konto Mitglied von `sysadmin` ist.

```sql
SELECT
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin;
GO
```

Erwartetes Ergebnis:

```text
0
```

Genau diesen Zustand wollen wir beibehalten.

## Das Konto soll Datenbanken erstellen

Wenn ein Konto Datenbanken erstellen soll, benötigt es nicht automatisch `sysadmin`.

Wir können folgende Rolle verwenden:

```sql
ALTER SERVER ROLE [dbcreator]
ADD MEMBER [SQLDeployDemo];
GO
```

Jetzt kann das Konto Datenbanken erstellen, kontrolliert aber weiterhin nicht die gesamte Instanz.

## Benutzerdefinierte Serverrolle

Nehmen wir an, das Konto braucht auch grundlegenden diagnostischen Zugriff.

Wir können eine benutzerdefinierte Serverrolle erstellen:

```sql
CREATE SERVER ROLE [DeployOperators];
GO
```

Anschließend erteilen wir ihr konkrete Berechtigungen:

```sql
GRANT VIEW SERVER STATE
TO [DeployOperators];
GO

GRANT VIEW ANY DATABASE
TO [DeployOperators];
GO
```

Und fügen das Konto zu dieser Rolle hinzu:

```sql
ALTER SERVER ROLE [DeployOperators]
ADD MEMBER [SQLDeployDemo];
GO
```

Nun können wir die Mitgliedschaft prüfen:

```sql
SELECT
    MemberPrincipal.name AS MemberName,
    RolePrincipal.name AS ServerRole
FROM sys.server_role_members AS RoleMember
INNER JOIN sys.server_principals AS RolePrincipal
    ON RolePrincipal.principal_id =
       RoleMember.role_principal_id
INNER JOIN sys.server_principals AS MemberPrincipal
    ON MemberPrincipal.principal_id =
       RoleMember.member_principal_id
WHERE MemberPrincipal.name = N'SQLDeployDemo'
ORDER BY RolePrincipal.name;
GO
```

Wir sollten Folgendes sehen:

```text
dbcreator
DeployOperators
```

Nicht angezeigt wird:

```text
sysadmin
```

Genau darum geht es.

## Positiver Test: Der Benutzer kann tun, was er benötigt

Wechseln wir den Sicherheitskontext.

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Prüfen wir, unter welcher Identität wir gerade arbeiten:

```sql
SELECT
    ORIGINAL_LOGIN() AS OriginalLogin,
    SUSER_SNAME() AS CurrentLogin;
GO
```

Nun führen wir die Operation aus, die das Konto tatsächlich ausführen soll:

```sql
CREATE DATABASE [DemoDeploymentDatabase];
GO
```

Wenn alles korrekt konfiguriert ist, wird die Datenbank erstellt.

Wir kehren zum vorherigen Kontext zurück:

```sql
REVERT;
GO
```

Das ist der erste Test des Sicherheitsmodells.

**Eine erlaubte Operation muss erfolgreich sein.**

## Negativer Test: Der Benutzer kann die Grenze nicht überschreiten

Das ist jedoch erst die Hälfte des Tests.

Ein gutes Berechtigungsmodell sollte auch bestätigen, dass der Benutzer **nichts tun kann, was er nicht tun soll**.

Wir wechseln erneut den Kontext:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Versuchen wir, das Konto zu `sysadmin` hinzuzufügen:

```sql
BEGIN TRY

    ALTER SERVER ROLE [sysadmin]
    ADD MEMBER [SQLDeployDemo];

END TRY
BEGIN CATCH

    PRINT 'OCZEKIWANY BŁĄD:';
    PRINT ERROR_MESSAGE();

END CATCH;
GO
```

Wir kehren zurück:

```sql
REVERT;
GO
```

Und prüfen nochmals:

```sql
SELECT
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin;
GO
```

Das Ergebnis sollte weiterhin lauten:

```text
0
```

Genau dieses Modell suchen wir.

Das Konto kann die benötigte Operation ausführen. Es kann die für es entworfene Grenze nicht überschreiten.

## Effektive Berechtigungen prüfen

Beim Entwurf der Sicherheit lohnt es sich, nicht nur zugewiesene Rollen zu analysieren, sondern auch effektive Berechtigungen zu prüfen.

SQL Server stellt hierfür unter anderem Folgendes zur Verfügung:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

SELECT
    permission_name
FROM sys.fn_my_permissions
(
    NULL,
    N'SERVER'
)
ORDER BY permission_name;
GO

REVERT;
GO
```

Auf diese Weise lässt sich feststellen, was das Konto unter Berücksichtigung der Rollenmitgliedschaften und direkt erteilten Berechtigungen tatsächlich tun kann.

## Auch SQL Server Agent benötigt nicht zwingend sysadmin

Ein weiteres häufiges Argument lautet:

> Das Konto muss Aufträge verwalten, also braucht es sysadmin.

Das muss es nicht.

SQL Server Agent besitzt ein eigenes Sicherheitsmodell. In der Datenbank `msdb` stehen drei grundlegende Rollen zur Verfügung:

```text
SQLAgentUserRole
SQLAgentReaderRole
SQLAgentOperatorRole
```

Jede bietet eine andere Zugriffsebene.

Für die Demo erstellen wir einen Benutzer:

```sql
USE [msdb];
GO

CREATE USER [SQLDeployDemo]
FOR LOGIN [SQLDeployDemo];
GO
```

Anschließend fügen wir ihn zu folgender Rolle hinzu:

```sql
ALTER ROLE [SQLAgentOperatorRole]
ADD MEMBER [SQLDeployDemo];
GO
```

Wir können die Mitgliedschaft prüfen:

```sql
SELECT
    DatabasePrincipal.name AS UserName,
    DatabaseRole.name AS RoleName
FROM sys.database_role_members AS RoleMember
INNER JOIN sys.database_principals AS DatabaseRole
    ON DatabaseRole.principal_id =
       RoleMember.role_principal_id
INNER JOIN sys.database_principals AS DatabasePrincipal
    ON DatabasePrincipal.principal_id =
       RoleMember.member_principal_id
WHERE DatabasePrincipal.name = N'SQLDeployDemo';
GO
```

Dadurch wird unser Benutzer noch immer nicht zum Administrator der gesamten Instanz.

## Einen Auftrag ohne sysadmin erstellen

Wechseln wir in den Kontext des Demo-Kontos:

```sql
USE [msdb];
GO

EXECUTE AS LOGIN = N'SQLDeployDemo';
GO
```

Wir erstellen einen einfachen Auftrag:

```sql
EXEC dbo.sp_add_job
    @job_name = N'DEMO - Least Privilege',
    @enabled = 1,
    @description =
        N'Job utworzony przez użytkownika bez sysadmin.';
GO
```

Wir fügen einen Schritt hinzu:

```sql
EXEC dbo.sp_add_jobstep
    @job_name = N'DEMO - Least Privilege',
    @step_name = N'Test T-SQL',
    @subsystem = N'TSQL',
    @database_name = N'master',
    @command = N'
        SELECT
            @@SERVERNAME AS ServerName,
            SUSER_SNAME() AS LoginName,
            SYSDATETIME() AS ExecutionTime;
    ';
GO
```

Wir weisen den Auftrag dem lokalen Server zu:

```sql
EXEC dbo.sp_add_jobserver
    @job_name = N'DEMO - Least Privilege';
GO
```

Wir kehren zum vorherigen Kontext zurück:

```sql
REVERT;
GO
```

Jetzt können wir den Eigentümer des Auftrags prüfen:

```sql
SELECT
    j.name AS JobName,
    SUSER_SNAME(j.owner_sid) AS JobOwner,
    j.enabled,
    j.description
FROM msdb.dbo.sysjobs AS j
WHERE j.name = N'DEMO - Least Privilege';
GO
```

Damit haben wir ein weiteres Beispiel für eine administrative Operation, die ohne vollständige Kontrolle über die Instanz ausgeführt werden kann.

## Was ist mit PowerShell und CmdExec?

Hier stoßen wir auf eine wichtige Grenze.

Ein `TSQL`-Schritt arbeitet innerhalb der Mechanismen von SQL Server.

SQL Server Agent kann aber auch Folgendes ausführen:

* PowerShell,
* CmdExec,
* SSIS,
* andere Subsysteme.

Solche Operationen können über die SQL-Server-Engine selbst hinausgehen.

Hier kommen zwei Mechanismen ins Spiel:

* **Credential**,
* **SQL Server Agent Proxy**.

Das Schema sieht ungefähr so aus:

```text
Login SQL
   |
   v
SQL Server Agent
   |
   v
Proxy
   |
   v
Credential
   |
   v
konto systemu operacyjnego
```

Statt:

```text
Login
   |
   v
sysadmin
   |
   v
wszystko
```

Ein Proxy ermöglicht die Kontrolle darüber, wer ein bestimmtes Subsystem unter welcher Systemidentität ausführen darf.

Das ist ein wesentlich besseres Modell, als die Rechte eines Benutzers nur deshalb auszuweiten, damit ein Auftrag funktioniert.

## Auch SSISDB hat ein eigenes Sicherheitsmodell

Bei SSIS gibt es eine ähnliche Situation.

Wenn wir den Integration Services Catalog verwenden, sollten wir nicht automatisch annehmen:

> SSIS-Deployment = sysadmin.

SSISDB besitzt ein eigenes Berechtigungsmodell.

Wir können unterscheiden zwischen:

* Administratoren des Katalogs,
* Personen, die Projekte bereitstellen,
* Operatoren, die Pakete ausführen,
* Benutzern, die nur auf ausgewählte Ordner oder Projekte zugreifen dürfen.

Wieder kommen wir auf dasselbe Prinzip zurück.

Wir fragen nicht:

> Welche möglichst mächtige Rolle kann ich vergeben?

Wir fragen:

> Welche konkrete Operation benötigt dieses Konto?

## Vorsicht bei securityadmin

In solchen Szenarien taucht häufig auch folgende Rolle auf:

```text
securityadmin
```

Man sollte jedoch vorsichtig mit ihr umgehen.

Wenn ein Konto Sicherheit verwalten muss, bedeutet das nicht automatisch, dass es die gesamte Sicherheit der Instanz verwalten soll.

Manchmal sind bessere Lösungen:

* eine benutzerdefinierte Serverrolle,
* konkrete `GRANT`-Anweisungen,
* Datenbankrollen,
* mit Zertifikaten signierte Prozeduren,
* Funktionstrennung.

Je mächtiger eine feste Rolle ist, desto genauer sollten ihre tatsächlichen Möglichkeiten analysiert werden.

## Sicherheit in beide Richtungen testen

Das ist eines der wichtigsten Prinzipien des gesamten Prozesses.

Sehr oft testen wir nur:

> Kann der Benutzer die Operation ausführen?

Das reicht nicht. Wir sollten zwei Fälle testen.

### Positiver Test

Die erlaubte Operation soll funktionieren.

Zum Beispiel:

```sql
CREATE DATABASE [DemoDeploymentDatabase];
```

### Negativer Test

Die verbotene Operation soll mit einem Fehler enden.

Zum Beispiel:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [SQLDeployDemo];
```

Erst wenn sich beide Fälle erwartungsgemäß verhalten, können wir sagen, dass die Sicherheitsgrenze korrekt funktioniert.

## Wie entwirft man Berechtigungen Schritt für Schritt?

Ein einfaches Schema hilft dabei.

### 1. Operationen identifizieren

Beispiel:

```text
CREATE DATABASE
VIEW SERVER STATE
CREATE JOB
START JOB
DEPLOY SSIS PROJECT
```

### 2. Geltungsbereich bestimmen

Betrifft die Operation:

* die gesamte Instanz,
* eine einzelne Datenbank,
* `msdb`,
* SSISDB,
* das Betriebssystem?

### 3. Mechanismus auswählen

Das kann sein:

* ein konkretes `GRANT`,
* eine feste Serverrolle,
* eine benutzerdefinierte Serverrolle,
* eine Datenbankrolle,
* eine SQL Server Agent-Rolle,
* ein Proxy,
* ein Credential,
* ein Zertifikat.

### 4. Minimale Berechtigungen erteilen

Nicht mehr als nötig.

### 5. Positiven Test durchführen

Prüfe, ob das Konto seine Arbeit erledigen kann.

### 6. Negativen Test durchführen

Prüfe, ob es darüber hinaus nichts Unzulässiges tun kann.

### 7. Modell dokumentieren

In einem halben Jahr sollte klar sein:

* warum das Konto eine bestimmte Berechtigung besitzt,
* wofür sie verwendet wird,
* welche Operationen erlaubt sind,
* welche Operationen verboten bleiben sollen.

## Vollständige Demo

Das folgende Skript fasst die grundlegende Konfiguration der Demo-Umgebung zusammen.

```sql
USE [master];
GO

CREATE LOGIN [SQLDeployDemo]
WITH

    PASSWORD = N'SQL-Demo-Only!2026',
    CHECK_POLICY = OFF,
    CHECK_EXPIRATION = OFF
;
GO

ALTER SERVER ROLE [dbcreator]
ADD MEMBER [SQLDeployDemo];
GO

CREATE SERVER ROLE [DeployOperators];
GO

GRANT VIEW SERVER STATE
TO [DeployOperators];
GO

GRANT VIEW ANY DATABASE
TO [DeployOperators];
GO

ALTER SERVER ROLE [DeployOperators]
ADD MEMBER [SQLDeployDemo];
GO

USE [msdb];
GO

CREATE USER [SQLDeployDemo]
FOR LOGIN [SQLDeployDemo];
GO

ALTER ROLE [SQLAgentOperatorRole]
ADD MEMBER [SQLDeployDemo];
GO
```

Positiver Test:

```sql
USE [master];
GO

EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

CREATE DATABASE [DemoDeploymentDatabase];
GO

REVERT;
GO
```

Negativer Test:

```sql
EXECUTE AS LOGIN = N'SQLDeployDemo';
GO

BEGIN TRY

    ALTER SERVER ROLE [sysadmin]
    ADD MEMBER [SQLDeployDemo];

END TRY
BEGIN CATCH

    PRINT 'OCZEKIWANY BŁĄD:';
    PRINT ERROR_MESSAGE();

END CATCH;
GO

REVERT;
GO
```

Zum Schluss prüfen wir den Zustand:

```sql
SELECT
    N'SQLDeployDemo' AS LoginName,
    IS_SRVROLEMEMBER
    (
        N'sysadmin',
        N'SQLDeployDemo'
    ) AS IsSysadmin,
    IS_SRVROLEMEMBER
    (
        N'dbcreator',
        N'SQLDeployDemo'
    ) AS IsDbCreator;
GO
```

Erwartetes Ergebnis:

```text
LoginName       IsSysadmin   IsDbCreator
--------------- ------------ -----------
SQLDeployDemo   0            1
```

Genau dieses Ergebnis fasst den gesamten Ansatz am besten zusammen.

Das Konto hat die benötigte Berechtigung.

Es hat keine vollständige Kontrolle über die Instanz.

## Zusammenfassung

`sysadmin` ist bequem.

Wenn ein Konto etwas nicht tun kann, lässt sich das Problem mit einer einzigen Anweisung beseitigen:

```sql
ALTER SERVER ROLE [sysadmin]
ADD MEMBER [...];
```

Die Aufgabe eines Administrators sollte sich jedoch nicht darauf beschränken, dass:

> es funktioniert.

Wir sollten auch wissen:

> warum es funktioniert und was der Benutzer sonst noch tun kann.

Statt `sysadmin` als Allheilmittel gegen jedes `permission denied` zu betrachten, lohnt es sich daher, die Anforderungen in konkrete Operationen zu zerlegen.

Datenbanken erstellen?

Erteile die passenden Berechtigungen zur Datenbankerstellung.

Diagnose?

Erteile konkrete diagnostische Berechtigungen.

SQL Server Agent?

Nutze das Sicherheitsmodell von `msdb`.

PowerShell oder CmdExec?

Nutze Proxy und Credential.

SSISDB?

Nutze das Sicherheitsmodell des Katalogs.

Erst wenn das Konto wirklich die vollständige Kontrolle über die Instanz benötigt, ist `sysadmin` eine gerechtfertigte Wahl.

Denn gut entworfene Sicherheit bedeutet nicht, dass der Benutzer alles tun kann.

Sie bedeutet, dass er **genau das tun kann, was er benötigt – und nichts mehr**.

> Definiere zuerst die Operation. Entwirf dann den Zugriff. Niemals umgekehrt.
