---
title: "ODBC i MultiSubnetFailover – czy aplikacja przetrwa przełączenie SQL Server FCI?"
date: 2026-12-27T20:31:00+01:00
draft: true
translationKey: "odbc-multisubnetfailover-sql-server"
slug: "odbc-multisubnetfailover-sql-server"
description: "Jak skonfigurować Microsoft ODBC Driver 18 dla SQL Server FCI i AG w wielu podsieciach, zweryfikować DNS, TLS i zmierzyć ponowne połączenie po failoverze."
categories: ["SQL Server"]
tags: ["SQL Server 2022","ODBC","FCI","WSFC","MultiSubnetFailover","Wysoka dostępność","DBA"]
---

## Klaster przełączył się poprawnie. A aplikacja?

Wyobraźmy sobie instancję SQL Server 2022 FCI pracującą na dwóch węzłach, w dwóch różnych podsieciach. Rola SQL Server przełącza się na drugi węzeł. Klaster jest online. SQL Server uruchomiony. Mimo to aplikacja przez pewien czas nie może nawiązać połączenia.

Pojawia się pytanie: czy sterownik ODBC obsługuje parametr MultiSubnetFailover?

**Tak.** W Microsoft ODBC Driver for SQL Server właściwy zapis to `MultiSubnetFailover=Yes`. W tym artykule skupiam się na klasycznych wdrożeniach FCI i AG na Windows Server, a przykłady wykonuję z klienta Windows w laboratorium. Mechanizm nie jest ograniczony do klienta Windows: aktualne sterowniki ODBC obsługują go także na Linux i macOS, z uwzględnieniem wymagań platformy.

## 1. FCI to nie AG, a nazwa wirtualna to nie nazwa węzła

| Architektura | Punkt połączenia | Co zmienia się po failoverze? |
|---|---|---|
| SQL Server FCI | Wirtualna nazwa sieciowa instancji (VNN) | Właściciel roli, aktywny IP i fizyczny węzeł |
| Always On AG | Nazwa listenera grupy dostępności | Replika primary oraz aktywny IP listenera |

W FCI przełącza się instancja SQL Server, a aplikacja nadal korzysta z jej VNN. W AG przełącza się rola baz danych między replikami, a aplikacja używa listenera. W obu przypadkach klient nie powinien przypinać się do jednego fizycznego węzła ani jednego IP. Więcej o różnicach: [AG czy FCI](/posts/ag-vs-fci-sql-server/).

Przykładowa topologia FCI z fikcyjnymi adresami z zakresów dokumentacyjnych:

| Zasób | Podsieć A | Podsieć B |
|---|---|---|
| Węzeł | NODE01 | NODE02 |
| IP wirtualnej instancji | 192.0.2.10 | 198.51.100.10 |
| VNN (w obu lokalizacjach) | sql-fci.lab.example | sql-fci.lab.example |

Zależność zasobu nazwy sieciowej od adresów IP w standardowym wielopodsieciowym FCI jest typu OR; wystarczy prawidłowy aktywny adres dla lokalizacji właściciela. Nie oznacza to, że każdy klaster z dwoma interfejsami sieciowymi automatycznie jest FCI MultiSubnet.

## 2. DNS i kolejność prób połączenia

Przy `RegisterAllProvidersIP=1` (domyślne ustawienie wielopodsieciowego FCI) nazwa wirtualna rejestruje w DNS również adresy nieaktywne. Klient może otrzymać oba adresy, niezależnie od tego, który węzeł jest właścicielem roli. To zamierzone zachowanie.

Starsza biblioteka może próbować adresów kolejno. Jeżeli pierwszy adres jest nieosiągalny, traci czas na oczekiwanie. Nowsze sterowniki mogą stosować TNIR (TransparentNetworkIPResolution), czyli próbę pierwszego adresu, a następnie równoległe próby wszystkich rozpoznanych adresów. Dlatego nie należy zakładać, że `MultiSubnetFailover=No` zawsze oznacza wyłącznie próby sekwencyjne.

Przy `MultiSubnetFailover=Yes` sterownik podejmuje równoległe próby TCP do rozpoznanych adresów i szybciej ponawia próby TCP. Dla tej konfiguracji TNIR nie zmienia kolejności prób. Korzyść występuje także w klastrach jednopodsieciowych. Używam parametru dla FCI lub listenera AG, nie jako domyślnej optymalizacji każdej instancji standalone.

Przy `RegisterAllProvidersIP=0` rejestrowany jest tylko aktywny adres. Czas aktualizacji DNS i cache klienta (w tym HostRecordTTL) może wpłynąć na odzyskanie połączenia. MultiSubnetFailover nie odświeża magicznie DNS i nie naprawia nieprawidłowego routingu. Zmiana parametrów WSFC wymaga analizy wszystkich klientów oraz zatwierdzonego planu; nie modyfikuję ich tylko dlatego, że jeden starszy klient działa wolno.

## 3. Który sterownik ODBC?

| Sterownik | MultiSubnetFailover | Rekomendacja |
|---|---|---|
| Microsoft ODBC Driver 18 for SQL Server | Tak | Preferowany dla nowych wdrożeń |
| Microsoft ODBC Driver 17 for SQL Server | Tak | Możliwy w istniejących wdrożeniach; sprawdź wersję i wsparcie |
| Microsoft ODBC Driver 13.1 for SQL Server | Tak | Historyczny, nie wybieram do nowych wdrożeń |
| ODBC Driver 13.0 i starsze | Zależnie od wersji i platformy | Nie przyjmuję obsługi bez weryfikacji; tabela Microsoft wskazuje 13.1+ |
| SQL Server Native Client 11.0 ODBC | Tak | Rozwiązanie historyczne, niezalecane do nowych aplikacji |
| Wbudowany starszy sterownik o nazwie SQL Server | Nie zakładam obsługi | Migracja do aktualnego sterownika Microsoft |

Nie mylmy SQL Server Native Client **ODBC** z jego wariantem OLE DB. To różne interfejsy i możliwości. Równie ważne: zainstalowanie nowszego sterownika nie powoduje, że stary DSN automatycznie zacznie z niego korzystać.

## 4. Connection string ODBC Driver 18

W przykładzie Windows Authentication korzysta z tożsamości procesu aplikacji. Zastąp nazwę FCI, port oraz bazę rzeczywistymi wartościami. Connection string jest jedną linią.

```ini
Driver={ODBC Driver 18 for SQL Server};Server=tcp:sql-fci.lab.example,1433;Database=MyDatabase;Trusted_Connection=Yes;Encrypt=Yes;TrustServerCertificate=No;MultiSubnetFailover=Yes;
```

Kluczowe elementy:

- `Server=tcp:...` wymusza TCP; wskazuje VNN instancji FCI albo listener AG.
- Jawny port eliminuje zależność od wykrywania portu przez SQL Browser. 1433 to tylko przykład.
- `MultiSubnetFailover=Yes` włącza strategię łączenia z wieloma adresami. Nie łączę tego ustawienia z `Failover_Partner` (database mirroring).
- `Trusted_Connection=Yes` oznacza uwierzytelnianie zintegrowane. Do SQL Authentication potrzebne są inne, bezpiecznie dostarczone poświadczenia.
- `Encrypt=Yes;TrustServerCertificate=No` zapewnia szyfrowanie i standardową walidację certyfikatu. Driver 18 domyślnie wymaga szyfrowania; dlatego aktualizacja Driver 17 → 18 może ujawnić problemy z certyfikatem, które wcześniej nie były widoczne.

W FCI certyfikat serwera musi być poprawnie skonfigurowany na każdym możliwym węźle i odpowiadać używanej nazwie wirtualnej. Klient musi ufać jego łańcuchowi. Nie naprawiam błędu certyfikatu przez ustawienie TrustServerCertificate=Yes w produkcji. W SQL Server 2022 i nowszych można rozważyć Encrypt=Strict (TDS 8.0), jeżeli cały tor połączenia go obsługuje.

Dla Kerberosa weryfikuję SPN MSSQLSvc powiązany z właściwą usługą SQL Server, nazwą FQDN VNN/listenera i portem. MultiSubnetFailover nie zmienia mechanizmu uwierzytelniania i nie naprawia źle skonfigurowanych SPN. Dla AG odczyt kierowany na replikę secondary wymaga odrębnej konfiguracji read-only routing i ApplicationIntent=ReadOnly.

## 5. Diagnostyka od strony klienta

Na komputerze aplikacji sprawdzam zainstalowane sterowniki, architekturę i DSN.

```powershell
Get-OdbcDriver |
    Where-Object Name -match 'SQL Server' |
    Select-Object Name, Platform |
    Format-Table -AutoSize

[Environment]::Is64BitProcess

Get-OdbcDsn | Select-Object Name, DriverName, DsnType, Platform
```

Architektura aplikacji (32- lub 64-bitowa) musi odpowiadać sterownikowi i DSN. PowerShell pokazuje architekturę bieżącego procesu, nie dowolnej usługi aplikacyjnej; tę sprawdzam osobno. Na Windows odpowiedni ODBC Data Source Administrator to `System32\odbcad32.exe` dla 64 bitów i `SysWOW64\odbcad32.exe` dla 32 bitów. W aplikacji sprawdzam faktyczny connection string / DSN, bez ujawniania sekretów.

Następnie sprawdzam DNS oraz dostępność każdego zwróconego adresu IPv4 na właściwym porcie:

```powershell
$Name = 'sql-fci.lab.example'
$Port = 1433

$IPs = Resolve-DnsName -Name $Name -Type A -ErrorAction Stop |
    Where-Object IPAddress |
    Select-Object -ExpandProperty IPAddress -Unique

foreach ($IP in $IPs) {
    Test-NetConnection -ComputerName $IP -Port $Port |
        Select-Object ComputerName, RemoteAddress, RemotePort, TcpTestSucceeded
}
```

Gdy IP zapasowy nie odpowiada w danej chwili, może to być całkowicie prawidłowe. Test-NetConnection sprawdza TCP, nie logowanie SQL ani TLS. W scenariuszu IPv6 sprawdzam odpowiednio również rekordy AAAA i ich porty.

Po stronie klastra odczytuję stan zasobów roli FCI oraz ustawienia **jej** zasobu Network Name (nie nazwy administracyjnej całego WSFC). Poniższe polecenia są tylko odczytowe; uruchamiam je z uprawnionego hosta zarządzającego z modułem FailoverClusters.

```powershell
Import-Module FailoverClusters -ErrorAction Stop
$Role = 'SQL Server (MSSQLSERVER)' # Replace with the actual FCI role.

$Resources = Get-ClusterGroup -Name $Role | Get-ClusterResource
$Resources | Format-Table Name, ResourceType, State, OwnerNode

$Resources |
    Where-Object ResourceType -eq 'Network Name' |
    Get-ClusterParameter |
    Where-Object Name -in 'RegisterAllProvidersIP', 'HostRecordTTL' |
    Format-Table Name, Value
```

Nie zmieniam RegisterAllProvidersIP ani HostRecordTTL w trakcie tej diagnostyki.

## 6. Gdzie naprawdę się połączyłem?

W nowo zestawionej sesji aplikacyjnej uruchamiam:

```sql
SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ServerName')) AS InstanceName,
       CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')) AS PhysicalNode,
       CONVERT(nvarchar(48), CONNECTIONPROPERTY('local_net_address')) AS LocalIP,
       CONVERT(int, CONNECTIONPROPERTY('local_tcp_port')) AS LocalPort,
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('net_transport')) AS Transport,
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('auth_scheme')) AS AuthScheme,
       DB_NAME() AS DatabaseName,
       ORIGINAL_LOGIN() AS OriginalLogin;
```

Dla FCI po kontrolowanym przełączeniu oczekuję zmiany PhysicalNode i, w tej topologii, LocalIP. InstanceName pozostaje nazwą tej samej instancji wirtualnej. Transport powinien wskazywać TCP. AuthScheme pozwala sprawdzić, czy uwierzytelnianie zintegrowane faktycznie wybrało Kerberos, czy NTLM. Samo szyfrowanie należy w razie potrzeby zweryfikować również po stronie klienta lub przez encrypt_option w sys.dm_exec_connections z odpowiednimi prawami.

## 7. Laboratorium: zmierzmy, zamiast zakładać

W kontrolowanym środowisku testowym przygotowuję prosty probe korzystający z rzeczywistego ODBC Driver 18, nie ze SqlClient. Używam Windows PowerShell 5.1 i uruchamiam skrypt jako uprawniona tożsamość testowa, o odpowiedniej architekturze, na komputerze klienta. Parametry FCI i bazy są przykładowe. Skrypt nie dokonuje failoveru, otwiera jedno połączenie i wykonuje odczyt. ConnectRetryCount=0 wyłącza odzyskiwanie nieaktywnych połączeń w tej próbie.

```powershell
# Save as Test-FciOdbc.ps1. Run once in a new Windows PowerShell process.
param(
    [ValidateSet('Yes','No')]
    [string]$MultiSubnetFailover = 'Yes'
)

$ErrorActionPreference = 'Stop'
$cs = 'Driver={ODBC Driver 18 for SQL Server};' +
      'Server=tcp:sql-fci.lab.example,1433;Database=MyDatabase;' +
      'Trusted_Connection=Yes;Encrypt=Yes;TrustServerCertificate=No;' +
      "MultiSubnetFailover=$MultiSubnetFailover;ConnectRetryCount=0;"

$cn = [System.Data.Odbc.OdbcConnection]::new($cs)
$clock = [Diagnostics.Stopwatch]::StartNew()
$startedUtc = [datetime]::UtcNow
$cmd = $null
$reader = $null
$stage = 'Open'

try {
    $cn.Open()
    $clock.Stop()
    $stage = 'Query'
    $cmd = $cn.CreateCommand()
    $cmd.CommandTimeout = 10
    $cmd.CommandText = @'
SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')),
       CONVERT(nvarchar(48), CONNECTIONPROPERTY('local_net_address')),
       CONVERT(nvarchar(20), CONNECTIONPROPERTY('auth_scheme'));
'@
    $reader = $cmd.ExecuteReader()
    if (-not $reader.Read()) { throw 'No diagnostic row returned.' }

    [pscustomobject]@{
        StartedUtc = $startedUtc.ToString('o')
        MultiSubnetFailover = $MultiSubnetFailover
        OpenMs = $clock.ElapsedMilliseconds
        PhysicalNode = $reader.GetValue(0)
        LocalIP = $reader.GetValue(1)
        AuthScheme = $reader.GetValue(2)
        Result = 'PASS'
    }
}
catch {
    $clock.Stop()
    [pscustomobject]@{
        StartedUtc = $startedUtc.ToString('o')
        MultiSubnetFailover = $MultiSubnetFailover
        Stage = $stage
        OpenAttemptMs = $clock.ElapsedMilliseconds
        Result = 'FAIL'
        Error = $_.Exception.Message
    }
}
finally {
    if ($reader) { $reader.Dispose() }
    if ($cmd) { $cmd.Dispose() }
    $cn.Dispose()
}
```

Każdą próbę uruchamiam w nowym procesie, aby nie odziedziczyć połączeń z puli poprzedniej próby. Przykład dwóch osobnych uruchomień przy tym samym stanie klastra:

```powershell
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover Yes
powershell.exe -NoProfile -File .\Test-FciOdbc.ps1 -MultiSubnetFailover No
```

Plan pomiaru:

1. Ustal i zapisz wersję sterownika, DNS, właściciela roli oraz poprawność certyfikatu. Utrzymuj identyczne warunki (w tym timeout logowania) w obu wariantach.
2. Przed przełączeniem wykonaj kilka prób Yes i No. Zapisz StartedUtc, OpenMs, PhysicalNode, LocalIP, AuthScheme i ewentualne błędy.
3. W zatwierdzonym oknie laboratorium przełącz rolę FCI między podsieciami za pomocą standardowej procedury administratora. Z innego klienta wykonuj powtarzane, ograniczone próby połączenia, notując chwile rozpoczęcia failoveru, gotowości roli i pierwszego udanego połączenia.
4. Powtórz procedurę w obu kierunkach z Yes i No, uwzględniając TNIR oraz cache DNS. Porównaj rozkład wyników i czas powrotu aplikacji; nie porównuj pojedynczych losowych pomiarów.
5. Oddzielnie przetestuj rzeczywiste zachowanie aplikacji, w tym połączenia z puli, transakcje i obsługę błędów.

OpenMs to czas wywołania Open(), nie czas failoveru. FAIL zawiera fazę błędu i czas próby Open(). Timeout logowania (ODBC SQL_ATTR_LOGIN_TIMEOUT) różni się od timeoutu zapytania. Nie zakładam konkretnego wyniku liczbowego bez rzeczywistych testów; powyższy skrypt to propozycja eksperymentu, nie raport z przeprowadzonego pomiaru.

## 8. Czego MultiSubnetFailover nie zapewnia?

Nie utrzymuje trwającej sesji przy przełączeniu FCI i nie gwarantuje automatycznego odtworzenia aktywnej transakcji. Po failoverze aplikacja musi być przygotowana na zerwane połączenie oraz niejednoznaczny wynik operacji zapisu (serwer mógł wykonać COMMIT, ale odpowiedź nie dotarła do klienta).

ConnectRetryCount i ConnectRetryInterval wspomagają odzyskiwanie kwalifikujących się bezczynnych połączeń; nie zastępują retry pierwszego połączenia. Ponawiam na poziomie aplikacji tylko błędy przejściowe, z ograniczoną liczbą prób, backoffem i maksymalnym czasem oczekiwania. Nie ponawiam nieprawidłowych haseł ani błędów walidacji certyfikatu. Zapisy powinny być idempotentne albo mieć sposób weryfikacji wyniku przed ponowieniem. MultiSubnetFailover nie zastępuje testu DR ani planu RTO i RPO.

## 9. Checklista DBA i dewelopera

- [ ] Właściwy, wspierany sterownik i zgodność architektury aplikacji.
- [ ] TCP do VNN FCI / listenera AG z rzeczywistym portem.
- [ ] MultiSubnetFailover=Yes w aktywnej konfiguracji aplikacji.
- [ ] Zweryfikowany DNS, IP, routing, firewall oraz zależności WSFC.
- [ ] Poprawny TLS, zaufany certyfikat i prawidłowe SPN.
- [ ] Test przed/po przełączeniu w obu kierunkach z klienta aplikacji.
- [ ] Uzgodnione timeouty, retry i zachowanie transakcji w aplikacji.
- [ ] Zmierzone RTO z perspektywy użytkownika.

## Podsumowanie

ODBC obsługuje MultiSubnetFailover. W SQL Server FCI prawidłowa nazwa wirtualna, aktualny sterownik, DNS i certyfikat są równie istotne jak sam parametr. Wysoka dostępność instancji nie jest jeszcze wysoką dostępnością aplikacji.

**Failover kończy się dla użytkownika wtedy, gdy aplikacja znów może bezpiecznie wykonać swoją operację.**

## Dokumentacja Microsoft

- [ODBC Driver – high availability and disaster recovery](https://learn.microsoft.com/en-gb/sql/connect/odbc/odbc-driver-support-for-high-availability-disaster-recovery?view=sql-server-ver17)
- [SQL Server multi-subnet clustering](https://learn.microsoft.com/en-us/sql/sql-server/failover-clusters/windows/sql-server-multi-subnet-clustering-sql-server)
- [Driver and client connectivity support for availability groups](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/always-on-client-connectivity-sql-server?view=sql-server-ver16)
- [Configure ODBC connections to Microsoft SQL](https://learn.microsoft.com/en-gb/sql/connect/odbc/configure-connections?view=sql-server-ver17)
- [DSN and connection string keywords and attributes](https://learn.microsoft.com/en-us/sql/connect/odbc/dsn-connection-string-attribute)
- [Transparent Network IP Resolution](https://learn.microsoft.com/en-us/sql/connect/odbc/using-transparent-network-ip-resolution)
- [SQL Server Native Client – high availability and disaster recovery](https://learn.microsoft.com/en-us/sql/relational-databases/native-client/features/sql-server-native-client-support-for-high-availability-disaster-recovery)
- [ODBC Driver major version differences](https://learn.microsoft.com/en-us/sql/connect/odbc/major-version-differences)
