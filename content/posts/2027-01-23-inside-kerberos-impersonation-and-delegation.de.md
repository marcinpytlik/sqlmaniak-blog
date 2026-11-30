---
title: "Inside Kerberos #8 — Impersonation, Protocol Transition und Delegierung"
date: 2027-01-23T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-impersonation-and-delegation"
description: "Inside Kerberos #8 — Impersonation, Protocol Transition und Delegierung"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "KCD", "RBCD", "Active Directory", "SQL Server 2022"]
---

## 1. Drei Sicherheitsgrenzen

Wir setzen das Beispiel fort: FIRMA\marcin nutzt https://aplikacja.firma.pl, Anwendung A läuft als FIRMA\aplikacja, SQLB.firma.pl:1313 als FIRMA\gMSA_SQL02$. Die Authentifizierung einer Anfrage, die Codeausführung im Benutzerkontext und der Zugriff auf einen entfernten Dienst sind unterschiedliche Vorgänge. In ASP.NET Core auf Windows bedeutet ein ClaimsPrincipal nicht, dass ein Windows-Token verfügbar ist. Der Prozess besitzt ein primäres Token; ein Thread kann ein Impersonation-Token besitzen.

| Windows-Tokenebene | Bedeutung |
|---|---|
| Anonymous | Server kann den Client nicht identifizieren |
| Identification | Identität und Sicherheitsinformationen können ermittelt werden |
| Impersonation | Server kann lokal als Client handeln |
| Delegation | Server kann Client auch entfernt vertreten, abhängig von Anmeldedaten und Richtlinie |

Die Tokenebene ist ein Diagnosehinweis, keine Garantie für eine erfolgreiche SQL-Verbindung. Entscheidend sind Identität und Protokoll einer tatsächlichen Sitzung.

![Impersonation und Delegierung](/images/inside-kerberos/08-token-boundary-de.svg)

## 2. Impersonation in einer Anwendung

ASP.NET Core führt Code standardmäßig unter der Prozessidentität aus. Bei Windows-Authentifizierung kann die WindowsIdentity der Anfrage verwendet und die Verbindung explizit in diesem Kontext geöffnet werden. Der Ausschnitt erfordert Windows, eine authentifizierte Anfrage, Microsoft.Data.SqlClient und eine passende Hostkonfiguration. Er erzeugt kein Token aus einem textuellen Benutzernamen.

```csharp
if (HttpContext.User.Identity is not WindowsIdentity identity ||
    !identity.IsAuthenticated)
    throw new InvalidOperationException("Windows identity required.");

await WindowsIdentity.RunImpersonatedAsync(identity.AccessToken, async () =>
{
    using var current = WindowsIdentity.GetCurrent();
    // Log identity and impersonation level only, never token data.
    logger.LogInformation("Identity={Identity}; Level={Level}",
        current.Name, current.ImpersonationLevel);
    await using var connection = new SqlConnection(cs);
    await connection.OpenAsync();
    // Execute and dispose within the impersonated context.
});
```

cs verwendet Integrated Security=True, Encrypt=True und TrustServerCertificate=False. Verbindungspooling berücksichtigt die Windows-Identität; Pooling=False kann in einem kontrollierten Test verwendet werden. Operationen nicht außerhalb des Impersonation-Bereichs ausführen. Claims aus Formularen oder OIDC sind nicht automatisch Windows-Token.

## 3. Klassische KCD: Kerberos beim ersten Hop

Die Arbeitsstation erhält ein Ticket für HTTP/aplikacja.firma.pl und präsentiert es A. Dienst A benötigt weder Passwort noch TGT des Benutzers. Bei Service for User to Proxy (S4U2Proxy) legt A dem KDC eigene TGS-Anmeldedaten und das Evidence Ticket des Benutzers für A vor und fordert den Ziel-SPN von SQL an. Das KDC prüft unter anderem das forwardable-Flag, erlaubte Dienste und Einschränkungen des Benutzerkontos. Sind die Bedingungen erfüllt, stellt es ein Ticket für B im Namen des Benutzers sowie einen Sitzungsschlüssel für A aus. B prüft das Ticket mit seinem Dienstschlüssel; SQL autorisiert den Benutzer.

Die klassische Konfiguration „Use Kerberos only“ entspricht msDS-AllowedToDelegateTo auf dem tatsächlichen Dienstkonto A, ohne TrustedToAuthForDelegation zu aktivieren. In IIS hängt der tatsächliche HTTP-SPN-Besitzer von kernel-mode authentication und useAppPoolCredentials ab.

## 4. Protocol Transition: erster Hop ohne Kerberos

Hat die Anwendung den Benutzer anders authentifiziert (z. B. per Zertifikat), kann sie bei geeignetem Vertrauen und entsprechender Implementierung ein Kerberos-Ticket in dessen Namen erhalten. Sie muss die authentifizierte Identität zuverlässig einem AD-Konto zuordnen. Niemals einen Benutzernamen aus einem beliebigen HTTP-Parameter übernehmen.

Service for User to Self (S4U2Self): A fordert mit seinem eigenen TGT ein Ticket für den eigenen Dienst im Namen des Benutzers an. Das Ticket enthält die Benutzeridentität, ist aber weder dessen TGT noch ein Beweis, dass der Benutzer selbst Kerberos zur Anmeldung bei A verwendet hat. S4U2Self allein ermöglicht keinen SQL-Zugriff.

S4U2Proxy: A verwendet das erhaltene Evidence Ticket und fordert ein Ticket für B an. Klassische Protocol Transition benötigt das entsprechende Flag TrustedToAuthForDelegation („Use any authentication protocol“) und die Ziel-SPN-Liste. S4U2Self kann ohne dieses Flag existieren; ein forwardable-Ticket und die weitere Delegierung hängen jedoch von der Richtlinie ab. Benutzereinschränkungen gelten weiterhin.

![S4U2Self und S4U2Proxy](/images/inside-kerberos/08-s4u-flow-de.svg)

Dies ist kein Rezept zur automatischen Umwandlung beliebiger OIDC-Anmeldungen in Kerberos. Der Host muss einen geeigneten Mechanismus zur Beschaffung eines Windows-Kontexts unterstützen. Ein für Protocol Transition vertrauenswürdiger Dienst ist eine besonders sensible Vertrauensgrenze: Das KDC verlässt sich bei der Feststellung der Benutzeridentität auf ihn.

## 5. RBCD: Vertrauen auf der Ressourcenseite

Resource-Based Constrained Delegation (RBCD) verlagert die Richtlinie auf das Ziel-Dienstkonto B. msDS-AllowedToActOnBehalfOfOtherIdentity ist ein Sicherheitsdeskriptor; die PowerShell-Eigenschaft PrincipalsAllowedToDelegateToAccount hilft bei dessen Prüfung. A benötigt für diesen Pfad keine klassische Liste erlaubter SPNs. Bei RBCD kann S4U2Proxy unter bestimmten Bedingungen ein non-forwardable S4U2Self-Ticket eines nicht von Delegierung ausgeschlossenen Benutzers akzeptieren; dies umgeht keinen Kontoschutz.

![Klassische KCD und RBCD](/images/inside-kerberos/08-delegation-trust-de.svg)

| Modell | Ort der Richtlinie | Umfang |
|---|---|---|
| Klassische KCD | Konto A | Liste der Ziel-SPNs |
| Klassische KCD + Protocol Transition | Konto A | SPN-Liste und Berechtigung zum Protokollwechsel |
| RBCD | Konto B | Vertrauenswürdige Quelldienstidentitäten |

RBCD beschränkt Vertrauen auf das Ressourcenkonto, nicht auf einen einzelnen SPN dieses Kontos; dedizierte Dienstidentitäten und Kontrolle der Schreibrechte auf AD-Objekte sind daher wichtig. RBCD ist kein automatischer KCD-Ersatz für jedes Produkt.

**SQL-Server-Supportgrenze:** Die Linked-Servers-Dokumentation nennt Pass-through mit eingeschränkter Delegierung ab SQL Server 2017 CU17, schließt RBCD jedoch aus. Webanwendung → SQL ist ein anderer Pfad; prüfe die Unterstützung von Host, Treiber und Konfiguration. Verwende keinen Linked Server als RBCD-Validierungstest.

## 6. Diagnose ohne AD-Änderungen

Diese schreibgeschützten Abfragen benötigen das ActiveDirectory-Modul und passende Berechtigungen. Wir gehen von einem gewöhnlichen Anwendungskonto und einem SQL-gMSA aus. Verwende bei anderen Kontotypen entsprechend Get-ADUser, Get-ADServiceAccount oder Get-ADComputer.

```powershell
setspn -Q HTTP/aplikacja.firma.pl
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
Get-ADUser aplikacja -Properties ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation |
    Select-Object Name,ServicePrincipalName,msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation
Get-ADServiceAccount gMSA_SQL02 -Properties PrincipalsAllowedToDelegateToAccount |
    Select-Object Name,PrincipalsAllowedToDelegateToAccount
Get-ADUser marcin -Properties AccountNotDelegated |
    Select-Object Name,AccountNotDelegated
Get-ADAccountAuthorizationGroup -Identity marcin |
    Select-Object Name,SID
```

Prüfe Mitgliedschaft in Protected Users (SID der Domänengruppe endet auf RID 525) und AccountNotDelegated. Schwäche diesen Schutz nicht zur Reparatur einer Anwendung. klist auf dem Client zeigt Tickets seiner Anmeldesitzung, nicht automatisch die von Dienst A. DC-Ereignis 4769 kann bei aktiviertem Audit helfen; korreliere Zeit, Konto und Dienst. Ein fehlendes neues Ereignis schließt ein gecachtes Ticket nicht aus.

## 7. Labormatrix und erwartete Ergebnisse

Verwende in einer isolierten Domäne separate Konten, vertrauenswürdiges TLS und minimale SQL-Rechte. Prüfe zuerst die Verbindung im eigenen Anwendungskontext, dann Impersonation und klassische KCD. Protocol Transition und RBCD sind separate Tests mit einem unterstützenden Host. Keine Produktionsrichtlinien ändern oder uneingeschränkte Delegierung aktivieren.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort;
```

| Test | Erwartetes Ergebnis |
|---|---|
| Anwendungskonto ohne Impersonation | FIRMA\aplikacja, KERBEROS bei korrektem SPN |
| Impersonation ohne wirksame Delegierung | Remotezugriff kann abgelehnt werden |
| Klassische KCD, gültiger erster Hop | FIRMA\marcin, KERBEROS |
| Protocol Transition, unterstützter Host | FIRMA\marcin, KERBEROS |
| RBCD, unterstützter Host und gültige Richtlinie | FIRMA\marcin, KERBEROS |
| Vor Delegierung geschützter Benutzer | Erwartete Delegierung nicht verfügbar |

Erfasse tatsächliche Ergebnisse, nicht erwartete Werte als Messungen. Nicht jeder Fehler ist ANONYMOUS LOGON. SQL-Login, CONNECT SQL und Objektrechte gelten weiterhin. Die Tests wurden bei der Artikelerstellung nicht in einer realen AD/SQL-Umgebung ausgeführt.

## 8. Fazit

Impersonation bestimmt, in wessen Kontext Code ausgeführt wird. Delegierung bestimmt, ob ein Dienst sich entfernt im Namen des Benutzers authentifizieren kann. Protocol Transition ermöglicht einem unterstützenden Dienst den Wechsel von einer anderen Authentifizierungsmethode zu Kerberos, entbindet ihn aber nicht von der Verantwortung für die Identität.

**S4U2Self liefert ein Ticket für den eigenen Dienst. S4U2Proxy liefert ein Ticket für einen anderen Dienst. Keines gewährt SELECT.**

Weiter: NTLM, Microsoft Entra ID und Zugriffstoken in Folge 9.

## Quellen

- [MS-SFU: S4U2Self](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/02636893-7a1f-4357-af9a-b672e3e3de13)
- [MS-SFU: S4U2Proxy](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/bde93b0e-f3c9-4ddf-9f44-e1453be7af5a)
- [MS-SFU: S4U2Proxy request and RBCD](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/ddb2cafd-1f01-4834-b52a-d4a5b34cd960)
- [ASP.NET Core Windows Authentication](https://learn.microsoft.com/en-us/aspnet/core/security/authentication/windowsauth?view=aspnetcore-10.0)
- [SQL Server Linked Servers](https://learn.microsoft.com/en-us/sql/relational-databases/linked-servers/linked-servers-database-engine?view=sql-server-ver16)

[Labormaterialien](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
