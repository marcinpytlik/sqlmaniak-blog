---
title: "Inside Kerberos #9 — Poza Kerberosem: NTLM, Entra ID i tokeny"
date: 2027-01-30T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-beyond-kerberos"
description: "Inside Kerberos #9 — Poza Kerberosem: NTLM, Entra ID i tokeny"
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "NTLM", "Microsoft Entra ID", "SQL Server 2022", "SqlClient"]
---

## 1. Cztery modele uwierzytelniania

Kontynuujemy przykład domeny FIRMA.PL, użytkownika FIRMA\marcin i SQLB.firma.pl:1313. Kerberos i NTLM to mechanizmy Windows Authentication; SQL Authentication weryfikuje login i hasło w silniku; Microsoft Entra ID wykorzystuje token dostępu. Nie są to cztery warianty Kerberosa. Przykłady dotyczą SQL Server 2022 i Microsoft.Data.SqlClient; przykłady Azure SQL są wyraźnie oznaczone. Uwierzytelnienie nie nadaje praw do danych.

![Cztery modele](/images/inside-kerberos/09-auth-models.svg)

## 2. NTLMv2 — challenge-response

NTLM (NT LAN Manager) nie korzysta z TGT ani SPN do wystawienia biletu. W uproszczeniu klient wysyła NEGOTIATE_MESSAGE, serwer odpowiada CHALLENGE_MESSAGE z losowym wyzwaniem, a klient zwraca AUTHENTICATE_MESSAGE z odpowiedzią kryptograficzną wyliczoną z materiału pochodzącego z hasła, wyzwania i dodatkowych danych NTLMv2. Hasło nie jest wysyłane jawnie. Dla konta domenowego serwer zwykle korzysta z kontrolera domeny przez Netlogon do walidacji odpowiedzi; dla kont lokalnych może używać lokalnej bazy kont. Nie oznacza to braku udziału AD. Klucze sesyjne umożliwiają ochronę komunikatów zależnie od negocjowanych opcji; NTLM nie zastępuje TLS.

![NTLM challenge-response](/images/inside-kerberos/09-ntlm.svg)

NTLMv2 nie daje gwarancji wzajemnego uwierzytelnienia porównywalnej z Kerberosem. Ryzyko relay i słabych konfiguracji wymaga ograniczenia NTLM, audytu, ochrony kanału i odpowiednich polityk. Nie włączamy NTLMv1 i nie osłabiamy polityk dla potrzeb testu.

## 3. Negotiate i Double Hop

Windows SSPI (Security Support Provider Interface) udostępnia pakiet Negotiate, który może wybrać Kerberos albo NTLM. Preferowany jest Kerberos, jeśli możliwe jest uzyskanie właściwego biletu. Niepoprawny SPN, użycie adresu IP lub brak zaufania mogą prowadzić do NTLM lub błędu, zależnie od klienta i polityki. Nie każdy błąd Kerberos powoduje fallback. Test wykonuj z innego komputera po TCP i FQDN; nie wyciągaj wniosków z lokalnego połączenia.

NTLM nie przekazuje poświadczeń użytkownika na drugi serwer w klasycznym Double Hop. Aplikacja może połączyć się jako własne konto; to nie jest delegacja. Wspierany Protocol Transition (odcinek 8) może zmienić pierwszy mechanizm na Kerberos dla drugiego połączenia, lecz wymaga odrębnej implementacji i zaufania. Samo Trusted_Connection=True nie rozwiązuje problemu.

```powershell
Resolve-DnsName SQLB.firma.pl
Test-NetConnection SQLB.firma.pl -Port 1313
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
klist
```

Polecenia nie zmieniają konfiguracji; klist pokazuje cache bieżącej sesji, nie wszystkie sesje usługi.

## 4. Active Directory a Microsoft Entra ID

AD DS zapewnia m.in. Kerberos, NTLM, LDAP, domenowe konta komputerów i polityki Windows. Microsoft Entra ID jest usługą tożsamości wykorzystującą m.in. OAuth 2.0 i OpenID Connect. Synchronizacja tożsamości nie czyni ich jednym protokołem. Token ID służący aplikacji do logowania użytkownika nie jest tokenem dostępu do SQL. Token dostępu musi być przeznaczony dla właściwego zasobu. Windows Authentication do SQL i Active Directory Integrated w SqlClient nie są synonimami: druga metoda pozyskuje token Entra w obsługiwanym środowisku.

## 5. Access Token i granice zaufania

Aplikacja uzyskuje token od Entra ID przy użyciu odpowiedniego przepływu OAuth. Token dostępu jest zwykle podpisanym JWT, ale klient powinien traktować go jako nieprzezroczysty sekret. Nie jest hasłem ani biletem TGS. Zasób weryfikuje podpis, wystawcę, odbiorcę, ważność i wymagane informacje o tożsamości; następnie SQL mapuje tożsamość na principal i sprawdza uprawnienia. Samo zdekodowanie JWT nie jest walidacją podpisu. Nie loguj tokenów, nie przesyłaj ich do internetowych dekoderów. TLS z walidacją certyfikatu jest konieczny.

![Przepływ tokenu](/images/inside-kerberos/09-entra-token.svg)

Tożsamość użytkownika może być reprezentowana przez token delegowany; aplikacja może też otrzymać token własnej tożsamości. Token dla API aplikacji nie jest automatycznie tokenem SQL. W obsługiwanych scenariuszach OAuth On-Behalf-Of wymaga wymiany tokenu na token właściwego zasobu i odpowiednich uprawnień; nie jest KCD.

## 6. Service Principal i Managed Identity

Service Principal reprezentuje aplikację w konkretnym tenant Entra. Application (client) ID, tenant ID i object ID to różne identyfikatory. Poświadczeniem może być sekret, certyfikat lub federacja tożsamości, zależnie od przepływu. Tryb Active Directory Service Principal w connection stringu używa client ID i sekretu; certyfikat wymaga odpowiedniej metody pozyskania tokenu poza tym trybem.

Managed Identity jest tożsamością zarządzaną przez platformę Azure dla wspieranego zasobu wykonującego aplikację. System-assigned jest związana z cyklem życia zasobu; user-assigned jest osobnym zasobem. Aplikacja uzyskuje token bez samodzielnego przechowywania hasła. Nie oznacza to automatycznych praw SQL ani dostępności managed identity na dowolnym lokalnym serwerze. Tożsamość klienta i tożsamość używana przez sam serwer SQL do komunikacji z Entra to odrębne role.

## 7. SQL Server 2022 a Azure SQL

SQL Server 2022 wprowadza uwierzytelnianie Entra na Windows i Linux w obsługiwanych konfiguracjach. Azure Arc udostępnia konfigurację z rejestracją aplikacji; dokumentacja przewiduje również konfigurację SQL Server na Windows bez Arc. Azure VM ma własną ścieżkę konfiguracji. Nie zakładaj, że sama instalacja SQL Server 2022, domena lub synchronizacja kont wystarczy. Potrzebne są m.in. konfiguracja tenant, administrator Entra, zaufane TLS i odpowiednia łączność/usługa katalogowa. Według dokumentacji Arc konfiguracja managed identity po stronie serwera do uwierzytelniania Entra jest ograniczona do SQL Server 2025 na Windows; nie myl jej z managed identity klienta uzyskującego token. Zweryfikuj aktualne wymagania konkretnej platformy przed wdrożeniem.

Dla Azure SQL Database administrator może w odpowiedniej bazie utworzyć użytkownika Entra (przykład, wymaga wcześniej skonfigurowanego administratora i jednoznacznej tożsamości):

```sql
CREATE USER [AppIdentity] FROM EXTERNAL PROVIDER;
GRANT SELECT ON OBJECT::dbo.Probe TO [AppIdentity];
```

SQL Server 2022 ma własne zasady tworzenia zewnętrznych loginów i użytkowników; użyj dokumentacji tej wersji, nie przenoś automatycznie skryptu Azure SQL na instancję lokalną. Nie nadawaj db_owner dla testu odczytu.

## 8. SqlClient — connection string i token

Poniższe dwa przykłady dotyczą Azure SQL Database i wymagają wcześniejszego nadania praw tożsamości. Pierwszy wybiera system-assigned managed identity na wspieranym hoście. Dla user-assigned dodaj User ID z client ID w nowoczesnym SqlClient. Drugi używa service principal, a sekret pobierany jest z bezpiecznego magazynu, nie z repozytorium.

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Managed Identity;
Encrypt=True;TrustServerCertificate=False;
```

```text
Server=tcp:example.database.windows.net,1433;Database=KerberosLab;
Authentication=Active Directory Service Principal;
User ID=<client-id>;Password=<secret>;
Encrypt=True;TrustServerCertificate=False;
```

Od Microsoft.Data.SqlClient 7.0 tryby Entra obsługiwane przez sterownik wymagają dopasowanego pakietu Microsoft.Data.SqlClient.Extensions.Azure. W 6.1 mechanizmy są w sterowniku. Przykład poniżej używa jawnego tokenu przez Azure.Identity i SqlClient (dla Azure SQL Database, uwierzytelnienie przez system-assigned managed identity). Nie łącz AccessToken z Authentication, Integrated Security, User ID ani Password. Nie loguj tokenu.

```csharp
using Azure.Core;
using Azure.Identity;
using Microsoft.Data.SqlClient;

var credential = new ManagedIdentityCredential();
var token = await credential.GetTokenAsync(
    new TokenRequestContext(new[] { "https://database.windows.net/.default" }));
await using var connection = new SqlConnection(
    "Server=tcp:example.database.windows.net,1433;Database=KerberosLab;" +
    "Encrypt=True;TrustServerCertificate=False;Pooling=False;");
connection.AccessToken = token.Token;
await connection.OpenAsync();
```

To fragment ilustracyjny; Pooling=False służy wyłącznie izolowanemu testowi. W produkcji preferuj tryb sterownika lub stabilny AccessTokenCallback (dostępny od 5.2). Surowy AccessToken jest częścią klucza puli, podobnie jak callback; zmiana tokenu lub tworzenie nowych callbacków może fragmentować pule. Callback musi zwracać token tej samej tożsamości dla danego klucza puli. Zarządzaj ważnością tokenów, nie zakładaj, że każde Open tworzy fizyczne połączenie.

## 9. Diagnostyka DBA

Wykonaj zapytanie w rzeczywistej sesji klienta. auth_scheme jest wynikiem pomiaru: typowe wartości to KERBEROS, NTLM, SQL; dla federacji spotykane jest FEDAUTH, zależnie od platformy. Nie wpisuj oczekiwanej wartości jako wyniku testu.

```sql
SELECT ORIGINAL_LOGIN() AS OriginalLogin,
       SUSER_SNAME() AS SecurityContext,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport;
```

```sql
SELECT s.session_id, s.original_login_name, s.program_name,
       c.auth_scheme, c.encrypt_option, c.client_net_address
FROM sys.dm_exec_sessions AS s
JOIN sys.dm_exec_connections AS c ON c.session_id = s.session_id
WHERE s.is_user_process = 1;
```

Drugi raport wymaga właściwych praw diagnostycznych, np. VIEW SERVER PERFORMANCE STATE w SQL Server 2022. W Azure SQL obowiązują odrębne reguły widoczności. Dla Kerberos sprawdź SPN, cache i zdarzenia 4769 na DC; dla NTLM odpowiednie zdarzenia logowania i walidacji poświadczeń (np. 4776) przy włączonym audycie; dla Entra logi sign-in odpowiedniego typu principal oraz konfigurację tenant, zasobu i praw SQL. Nie loguj sekretów. HOST_NAME i APP_NAME są danymi klienta, nie dowodem tożsamości.

## 10. Macierz i laboratorium

| Model | Poświadczenie klienta | Tożsamość w SQL | KCD |
|---|---|---|---|
| Kerberos | Service Ticket | Konto Windows | Tylko przy odpowiedniej delegacji |
| NTLMv2 | Challenge-response | Konto Windows | Nie w samym NTLM |
| SQL Authentication | Login i hasło | Login SQL | Nie |
| Entra — użytkownik | Token dostępu | Principal Entra użytkownika | Nie |
| Entra — Service Principal / Managed Identity | Token dostępu | Principal aplikacji | Nie |

W odizolowanym labie zweryfikuj Kerberos, SQL Authentication i — jeśli polityka dopuszcza — istniejące połączenie NTLMv2. Nie wymuszaj NTLM przez zmianę produkcyjnych SPN. Test Entra wykonaj na wcześniej skonfigurowanej platformie, oddzielnie dla użytkownika i tożsamości aplikacji. Sprawdź dozwolony SELECT i odmowę zapisu. Zanotuj wersję serwera i sterownika, tożsamość, auth_scheme, TLS i wynik operacji. To oczekiwane scenariusze, nie wykonane pomiary.

**Zmiana protokołu uwierzytelniania nie zmienia zasady najmniejszych uprawnień. Token, bilet i hasło nie są uprawnieniami SELECT.**

W odcinku 10 połączymy te obserwacje w laboratorium ASP.NET Core.

## Źródła

- <https://learn.microsoft.com/en-us/windows-server/security/kerberos/ntlm-overview>
- <https://learn.microsoft.com/en-us/windows/win32/secauthn/microsoft-negotiate>
- <https://learn.microsoft.com/en-us/sql/relational-databases/security/authentication-access/azure-ad-authentication-sql-server-overview?view=sql-server-ver16>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql/azure-active-directory-authentication>
- <https://learn.microsoft.com/en-us/sql/sql-server/azure-arc/managed-identity>
- <https://learn.microsoft.com/en-us/sql/connect/ado-net/sql-server-connection-pooling>
- <https://learn.microsoft.com/en-us/dotnet/api/microsoft.data.sqlclient.sqlconnection.accesstokencallback>

[Materiały laboratoryjne](https://github.com/marcinpytlik/SQLManiak/tree/master/labs/InsideKerberos).
