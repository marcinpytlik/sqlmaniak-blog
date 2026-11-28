---
title: "Inside Kerberos #5 — Double Hop i Constrained Delegation"
date: 2027-01-02T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-double-hop"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 5."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

SSMS łączy się z SQL A, a SQL A wykonuje zapytanie do SQL B w imieniu użytkownika. Bilet A jest przeznaczony dla A. SQL A potrzebuje nowego biletu do B, którego klientem jest nadal użytkownik. Sam kontekst bezpieczeństwa nie daje prawa do takiego żądania.

```mermaid
sequenceDiagram
 participant C as SSMS
 participant K as KDC
 participant A as SQL A
 participant B as SQL B
 C->>K: TGS-REQ dla A
 K-->>C: Bilet A
 C->>A: AP-REQ
 A->>K: S4U2Proxy (własny TGT + evidence ticket A + SPN B)
 K-->>A: Bilet B w imieniu użytkownika (jeśli dozwolone)
 A->>B: AP-REQ z biletem B
 Note over B: Osobna autoryzacja SQL
```

Klasyczny KCD z Kerberos only wymaga odpowiedniego forwardable evidence ticket i dozwolonego SPN docelowego w msDS-AllowedToDelegateTo konta źródłowego. Użytkownik nie może być objęty ograniczeniem uniemożliwiającym delegację. SQL A uwierzytelnia własne żądanie swoim TGT; nie otrzymuje TGT użytkownika. KDC wystawia bilet B zaszyfrowany kluczem konta B i dostarcza nowy klucz sesyjny A.

Unconstrained delegation może udostępniać przekazany TGT użytkownika i jest znacznie bardziej ryzykowna. RBCD przenosi decyzję zaufania na konto zasobu docelowego (msDS-AllowedToActOnBehalfOfOtherIdentity); nie jest identyczna z klasycznym KCD. Protocol transition używa S4U2Self oraz S4U2Proxy i nie jest potrzebna w omawianym pierwszym Hop Kerberos.


![KCD: nowy bilet w imieniu użytkownika](/images/inside-kerberos/05-double-hop.svg)

## Dlaczego pierwszy Hop nie wystarcza?

Na A istnieje kontekst użytkownika oraz bilet do A. Nie oznacza to, że usługa ma poświadczenia pozwalające występować jako użytkownik wobec dowolnego zasobu. Bilet A jest przeznaczony dla A. W klasycznym KCD usługa korzysta z własnego TGT i przedstawia bilet dowodowy (evidence ticket), aby uzyskać nowy bilet do B.

KDC weryfikuje tożsamość A, bilet dowodowy, jego flagi oraz politykę delegacji. Jeśli żądanie zostanie zaakceptowane, tożsamością klienta w nowym bilecie jest KerberosLabUser, a odbiorcą B. A otrzymuje klucz sesyjny potrzebny do AP-REQ. B nadal samodzielnie sprawdza loginy i uprawnienia.

### Trzy modele zaufania

| Model | Gdzie zapisano zaufanie | Charakterystyka |
|---|---|---|
| Unconstrained | Konto A | Przekazany TGT, szeroki zakres, duże ryzyko |
| Klasyczny KCD | Konto A | Lista SPN dozwolonych usług |
| RBCD | Konto B | Zaufanie zasobu do principal A |

RBCD nie oznacza ograniczenia do jednej tabeli ani koniecznie do pojedynczego SPN na danym principal. W każdym modelu należy minimalizować zakres kont usługowych i uprawnień. Dla klasycznego KCD Kerberos only nie potrzebujemy protocol transition, gdy pierwszy Hop dostarcza odpowiedni bilet Kerberos.

### Co zmienia mapowanie Linked Server?

Current security context próbuje zachować bieżącą tożsamość. Jawne mapowanie na inny login oznacza inny model bezpieczeństwa i nie dowodzi delegacji. Konto usługi A może także łączyć się jako ono samo w odpowiednio zaprojektowanym procesie; to nie jest delegowanie użytkownika.

### Pytanie kontrolne

Czy SQL A przekazuje TGT użytkownika w klasycznym KCD? Nie. W omawianej wymianie S4U2Proxy używa własnego TGT i biletu dowodowego. Nie myl tego z unconstrained delegation.

## LAB

Na obu serwerach zapewnij login grupy z odcinka 4, na B także bazę i tabelę Probe. Na A zainstaluj wspierany provider MSOLEDBSQL, skonfiguruj poprawne certyfikaty TLS. W SSMS utwórz dedykowany Linked Server KERBEROS_LAB_B wskazujący SQLB.firma.pl,1313; Security: current security context, bez dodatkowych mapowań. Włącz Data Access. Nie używaj istniejącego produkcyjnego Linked Servera.

Z DEWELOPER połącz się z A i wykonaj:

```sql
SELECT ORIGINAL_LOGIN() AS LoginName, auth_scheme
FROM sys.dm_exec_connections WHERE session_id=@@SPID;

SELECT * FROM OPENQUERY([KERBEROS_LAB_B],
 'SELECT ORIGINAL_LOGIN() AS LoginName, SUSER_SNAME() AS SecurityContext');

SELECT * FROM OPENQUERY([KERBEROS_LAB_B],
 'SELECT Id FROM KerberosLab.dbo.Probe');
```

Bez delegacji oczekuj błędu drugiego połączenia, często ANONYMOUS LOGON. Jeśli działa, sprawdź istniejącą delegację lub mapowania zamiast zakładać, że KCD nie jest potrzebna.

Administrator AD w dedykowanym labie sprawdza stan:

```powershell
Get-ADServiceAccount gMSA_SQL01 -Properties msDS-AllowedToDelegateTo,TrustedForDelegation,TrustedToAuthForDelegation
Get-ADUser KerberosLabUser -Properties AccountNotDelegated
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
```

Po potwierdzeniu, że konto źródłowe nie korzysta z unconstrained delegation ani protocol transition, dodaj tylko brakującą wartość (nie zastępuj listy):

```powershell
Set-ADServiceAccount gMSA_SQL01 -Add @{
    'msDS-AllowedToDelegateTo'='MSSQLSvc/SQLB.firma.pl:1313'
}
```

Zapisz, czy wartość istniała wcześniej. Po replikacji AD i odświeżeniu kontekstów/biletów w labie powtórz test z nowej sesji SSMS. Oczekuj FIRMA\KerberosLabUser na B i odczytu Probe. DMV na B może wymagać dodatkowych praw diagnostycznych; nie nadawaj ich użytkownikowi tylko dla tego testu. Administrator może potwierdzić auth_scheme w osobnej sesji podczas wykonywania testu.

Rollback: usuń dodaną przez siebie wartość (tylko jeśli wcześniej nie istniała):

```powershell
Set-ADServiceAccount gMSA_SQL01 -Remove @{
    'msDS-AllowedToDelegateTo'='MSSQLSvc/SQLB.firma.pl:1313'
}
```

Usuń wyłącznie dedykowany Linked Server po zakończeniu: EXEC master.dbo.sp_dropserver N'KERBEROS_LAB_B', N'droplogins';. Istniejące bilety/połączenia mogą pozostać ważne przez pewien czas.

## Wniosek

KCD ogranicza usługi, nie prawa do tabel. SSIS Agent Proxy uruchomiony bezpośrednio pod kontem domenowym i czytający źródło jako to konto nie musi realizować Double Hop.

Dalej: [diagnostyka](/posts/2027-01-09-inside-kerberos-troubleshooting/).

Źródła: [MS-SFU](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-sfu/), [Kerberos constrained delegation overview](https://learn.microsoft.com/en-us/windows-server/security/kerberos/kerberos-constrained-delegation-overview).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
