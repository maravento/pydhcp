<!--
PyDHCP documentation
FILE: README.md
-->
# [PyDHCP](https://github.com/maravento)

[![status-maintained](https://img.shields.io/badge/status-maintained-purple.svg)](https://github.com/maravento/pydhcp)
[![last commit](https://img.shields.io/github/last-commit/maravento/pydhcp)](https://github.com/maravento/pydhcp)
[![Stargazers](https://img.shields.io/github/stars/maravento/pydhcp?label=Stargazers)](https://github.com/maravento/pydhcp/stargazers)
[![Twitter Follow](https://img.shields.io/twitter/follow/maraventostudio.svg)](https://twitter.com/maraventostudio)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p><code>isc-dhcp-server</code> reached end of life in 2022, leaving those who administer it on local networks without a direct path to migrate their configurations without reengineering.</p>
      <p>The most popular alternatives are Kea (also developed by ISC) and <code>dnsmasq</code>. Both use their own syntax and lease formats that differ from those of ISC DHCP. As a result, they cannot directly reuse existing files: migration requires translating configurations and adapting both the administration workflow and the <em>scripts</em> that depend on those formats.</p>
      <p>PyDHCP proposes an intermediate open-source solution for IPv4 local networks: it retains part of the configuration syntax and lease-file format of ISC DHCP to facilitate migration and incorporates local DNS resolution through Unbound, a capability also available in <code>dnsmasq</code> and additionally automates DHCP assignments from access control lists (ACLs) and includes per-client allocation controls and configuration backups.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p><code>isc-dhcp-server</code> alcanzó el fin de su ciclo de vida en 2022, dejando a quienes lo administran en redes locales sin una ruta directa para migrar sus configuraciones sin hacer reingeniería.</p>
      <p>Las alternativas más populares son Kea (desarrollado también por ISC) y <code>dnsmasq</code>. Ambos utilizan sintaxis propias y formatos de concesiones distintos a los de ISC DHCP. Por ello, no permiten reutilizar directamente los archivos existentes: la migración requiere traducir las configuraciones y adaptar tanto el flujo de administración como los <em>scripts</em> que dependan de esos formatos.</p>
      <p>PyDHCP propone una solución intermedia de código abierto para redes locales IPv4: conserva parte de la sintaxis de configuración y del formato de concesiones de ISC DHCP para facilitar la migración e incorpora resolución DNS local mediante Unbound, una capacidad presente también en <code>dnsmasq</code> y, adicionalmente, automatiza las asignaciones DHCP a partir de listas de control de acceso (ACL) e incluye controles de asignación por cliente y respaldos de configuración.</p>
    </td>
  </tr>
</table>

<!-- markdownlint-disable MD033 -->

## REQUIREMENTS

---

### Compatibility

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Only tested on Ubuntu 24.04/26.04 LTS. Other versions or distributions are not tested and are used at your own risk.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>Solo probado en Ubuntu 24.04/26.04 LTS. Otras versiones o distribuciones no están probadas y se usan bajo tu responsabilidad.</p>
    </td>
  </tr>
</table>

### Network

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <p>Installation and update require the following:</p>
      <ul>
        <li>Required interfaces must have an UP link and configured global IPv4.</li>
        <li>Internet access is required when installing or updating packages and downloading components.</li>
        <li>The selected LAN IPv4 must be static and persistent before deployment. Interactive installation can configure it using the current network manager.</li>
      </ul>
      <p>The operation continues if the applicable requirements above are met; otherwise, it aborts.</p>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <p>La instalación y actualización requieren lo siguiente:</p>
      <ul>
        <li>Las interfaces requeridas deben tener enlace UP e IPv4 global configurada.</li>
        <li>Se requiere Internet para instalar o actualizar paquetes y descargar componentes.</li>
        <li>La IPv4 LAN seleccionada debe ser estática y persistente antes del despliegue. La instalación interactiva puede configurarla con el gestor de red activo.</li>
      </ul>
      <p>La operación continúa si se cumplen los requisitos anteriores que correspondan; de lo contrario, aborta.</p>
    </td>
  </tr>
</table>

### Software

| Component | Requirements | Requisitos |
|---|---|---|
| Daemon | Python 3.8+ and systemd | Python 3.8+ y systemd |
| Installer packages | `python3-yaml`, `python3`, `systemd`, `iproute2`, `passwd`, `util-linux`, `coreutils`, `grep`, `sed`, `iputils-ping`, `findutils`, `libc-bin`, `logrotate`, `curl`, `zip`, `unzip`, `cron`, `perl`, `ncurses-bin`, `unbound`, `openssl`, `diffutils`. `--install` and `--update` install the missing ones | `--install` y `--update` instalan los paquetes que falten |
| Awk | A POSIX-compatible `awk` command must be available before installation and tool execution; no implementation is imposed | Debe existir un comando `awk` compatible con POSIX antes de instalar o ejecutar herramientas; no se impone una implementación |
| Optional WPAD | `apache2`, `apache2-bin`, `apache2-data`, `apache2-doc`, `apache2-utils`; the installer installs missing packages | `apache2`, `apache2-bin`, `apache2-data`, `apache2-doc`, `apache2-utils`. El instalador instala los paquetes ausentes |
| Optional Webmin module | Webmin, Perl and `ncurses-bin`, in addition to the shared command dependencies | Webmin, Perl y `ncurses-bin`, además de las dependencias de comandos compartidas |

## REPOSITORY STRUCTURE

---

```
pydhcp/                           # deployed to: /etc/pydhcp [1770 root:pydhcpd]
├── pydhcp.env                    # generated configuration [0640 root:pydhcpd]
├── acl/                          # PyDHCP-managed ACLs [0700 root:root]
│   └── blockdhcp.txt             # blocked MAC addresses [0600 root:root]
├── conf/
│   ├── forward.conf              # deployed to: /etc/unbound/unbound.conf.d/forward.conf [0644 root:root]
│   ├── blockdns.conf             # DNS blocklist, deployed to: /etc/unbound/unbound.conf.d/blockdns.conf [0644 root:root]
│   ├── allowdns.conf             # DNS allowlist, deployed to: /etc/unbound/unbound.conf.d/allowdns.conf [0644 root:root]
│   └── wpad.conf                 # deployed to: /etc/apache2/sites-available/wpad.conf [0644 root:root]
├── core/                         # DHCP daemon and state [1770 root:pydhcpd]
│   ├── pydhcpd.py                # IPv4 DHCP daemon [0755 root:root]
│   ├── pydns.py                  # essential DHCP/DNS synchronization [0750 root:root]
│   ├── pydhcpd.conf              # daemon configuration [0640 root:pydhcpd]
│   └── pydhcpd.leases            # generated DHCP leases [0640 pydhcpd:pydhcpd]
├── init.d/
│   └── pydhcpd                   # deployed to: /etc/init.d/pydhcpd [0750 root:root]
├── service/
│   ├── pydhcp-dns.service        # DNS publisher, deployed to /etc/systemd/system [0644 root:root]
│   ├── pydhcp-dns.path           # deployed to /etc/systemd/system; change watcher [0644 root:root]
│   ├── pydhcp-dns.timer          # deployed to /etc/systemd/system; reconciliation [0644 root:root]
│   └── pydhcpd.service           # deployed to: /etc/systemd/system/pydhcpd.service [0644 root:root]
├── tools/                        # administrative tools [0755 root:root]
│   ├── pydhcpenv.sh              # shared Bash configuration reader [0644 root:root]
│   ├── pybk.sh                   # configuration backup and restore [0750 root:root]
│   ├── pyleases.sh               # reconciles DHCP leases and ACLs [0750 root:root]
│   ├── pydnswebmin.sh            # optional Webmin installer for the DNS lists [0750 root:root]
│   └── pywebmin.sh               # optional Webmin installer [0750 root:root]
└── pysetup.sh                    # installer, updater and uninstaller
```

### Additional Installed Paths

```text
etc/
├── acl/                          # administrator-managed MAC lists [0700 root:root]
│   ├── mac-limited.txt           # limited clients [0600 root:root]
│   └── mac-unlimited.txt         # unlimited clients [0600 root:root]
├── apache2/
│   └── sites-enabled/
│       └── wpad.conf             # link to ../sites-available/wpad.conf [0777 root:root]
├── bak/
│   └── pydhcp                    # configuration backups [0700 root:root]
├── cron.d/
│   ├── pydhcp                    # scheduled tasks [0644 root:root]
│   ├── pydhcp.lock               # cron writer lock [0600 root:root]
│   └── serviceswatch             # shared watchdog task [0644 root:root]
├── default/
│   └── unbound                   # daemon options written by the installer
├── logrotate.d/
│   ├── pydhcp                    # log rotation policy [0644 root:root]
│   └── serviceswatch             # shared watchdog log rotation [0644 root:root]
├── scr/
│   └── serviceswatch.sh          # shared services watchdog, downloaded from vault [0750 root:root]
├── systemd/system/
│   ├── pydhcpd.service           # DHCP service [0644 root:root]
│   ├── pydhcp-dns.service        # DNS name publication [0644 root:root]
│   ├── pydhcp-dns.path           # lease/config change watcher [0644 root:root]
│   └── pydhcp-dns.timer          # reconciliation after five seconds of inactivity [0644 root:root]
└── unbound/
    └── unbound.conf.d/
        ├── allowdns.conf        # DNS allowlist [0644 root:root]
        ├── blockdns.conf        # DNS blocklist [0644 root:root]
        └── forward.conf         # active DNS configuration [0644 root:root]

var/
├── lib/
│   └── pydhcp-dns/               # publication state [0700 root:root]
│       ├── publish.lock          # serializes configuration and name publication
│       └── records.json          # records owned by pydns.py
├── log/
│   ├── pydhcp.log                # shared DHCP log [0640 pydhcpd:pydhcpd]
│   └── serviceswatch.log         # shared watchdog log [0640 root:adm after rotation]
└── www/
    └── wpad/                     # optional WPAD document root [0755 www-data:www-data]
        └── wpad.pac              # generated proxy configuration [0644 www-data:www-data]
```

## HOW TO USE

---

```bash
git clone --depth=1 https://github.com/maravento/pydhcp.git
cd pydhcp

# Install
sudo bash pysetup.sh --install

# Update
sudo bash pysetup.sh --update

# Uninstall
sudo bash pysetup.sh --uninstall

# Status
sudo bash pysetup.sh --status

# Interactive menu
sudo bash pysetup.sh

# Help
sudo bash pysetup.sh --help   # or -h
```

| Action | Description | Descripción |
|---|---|---|
| `sudo bash pysetup.sh` | Opens the interactive menu | Abre el menú interactivo |
| `sudo bash pysetup.sh --install` | Installs pydhcp. Aborts if already installed | Instala pydhcp. Aborta si ya está instalado |
| `sudo bash pysetup.sh --update` | Updates the code and preserves the user configuration | Actualiza el código y conserva la configuración del usuario |
| `sudo bash pysetup.sh --uninstall` | Removes pydhcp, with two confirmations up front. Asks separately whether to remove Unbound | Elimina pydhcp, con dos confirmaciones al inicio. Pregunta aparte si también elimina Unbound |
| `sudo bash pysetup.sh --status` | Shows service state, UDP 67 listeners, the configured interface and recent log lines. Resets the installer log at startup | Muestra el estado del servicio, las escuchas UDP 67, la interfaz configurada y las últimas líneas del log. Vacía el log del instalador al comenzar |
| `sudo bash pysetup.sh -h` | Shows the usage | Muestra el uso |

> `pysetup.sh` takes one action per run. Without arguments it opens the interactive menu, with the same four actions and an exit option.
>
> `pysetup.sh` ejecuta una acción por vez. Sin argumentos abre el menú interactivo, con las mismas cuatro acciones y una opción de salida.

## SCOPE

---

| SCOPE | ALCANCE |
|---|---|
| <ul><li>DHCPv4 address assignment on one LAN interface and one configured IPv4 subnet, with dynamic pools and static MAC/IP reservations.</li><li>Lease storage, renewal, release and expiration, with optional ICMP address-conflict checks and a limit on new allocations per MAC.</li><li>Generation of DHCP configuration from ACL lists: static reservations for authorized entries, a dynamic pool for unknown clients and denial of DHCP assignments to blocked MACs.</li><li>Advertisement of the local domain through DHCP option 15 and of DNS server addresses through option 6.</li><li>DNS forwarding through Unbound and automatic publication of local A/PTR records from valid static reservation names and active, unexpired DHCP client names. DHCP and DNS run as separate services.</li><li>On configuration regeneration, synchronization of Unbound listening addresses, permitted LAN subnet and local domain with pydhcp.env.</li><li>Optional PAC generation and HTTP hosting through Apache during installation, with URL advertisement through DHCP option 252. The installer checks Apache configuration and the PAC URL response.</li><li>Configuration backups, including Unbound, and optional tools that install two Webmin modules: PyDHCP and DNS lists. If Webmin is missing, they ask whether to install it.</li></ul> | <ul><li>Asignación de direcciones DHCPv4 en una interfaz LAN y una subred IPv4 configuradas, con pools dinámicos y reservas estáticas MAC/IP.</li><li>Almacenamiento, renovación, liberación y vencimiento de concesiones, con comprobación ICMP opcional de conflictos de direcciones y límite de nuevas asignaciones por MAC.</li><li>Generación de configuración DHCP desde listas ACL: reservas estáticas para las entradas autorizadas, un pool dinámico para clientes desconocidos y denegación de asignaciones DHCP a las MAC bloqueadas.</li><li>Anuncio del dominio local mediante la opción DHCP 15 y de las direcciones de servidores DNS mediante la opción 6.</li><li>Reenvío DNS mediante Unbound y publicación automática de registros A/PTR locales a partir de nombres válidos de reservas estáticas y clientes con concesiones activas y no vencidas. DHCP y DNS funcionan como servicios separados.</li><li>Al regenerar la configuración, sincronización de las direcciones de escucha de Unbound, la subred LAN permitida y el dominio local con pydhcp.env.</li><li>Generación opcional del PAC y publicación mediante HTTP con Apache durante la instalación, con anuncio de su URL mediante la opción DHCP 252. El instalador comprueba la configuración de Apache y la respuesta de la URL del PAC.</li><li>Respaldos de configuración, incluida la de Unbound, y herramientas opcionales que instalan dos módulos de Webmin: PyDHCP y listas DNS. Si falta Webmin, preguntan si desea instalarlo.</li></ul> |
| **OUT OF SCOPE** | **FUERA DE ALCANCE** |
| <ul><li>DHCPv6, BOOTP/PXE and DHCP service for multiple subnets.</li><li>LDAP integration, RFC 2136 DNS updates and advertisement of search domains through DHCP option 119.</li><li>Independent DHCP options for each host or class. DNS server addresses, the local domain and the WPAD URL are shared within the configured subnet.</li><li>Configuration of host network interfaces beyond the LAN IPv4 address, routing or router failover, and management of firewall rules or proxy access policies. DHCP ACLs govern address assignment, not network traffic.</li><li>Automatic PAC regeneration during --update, HTTPS deployment for the PAC server and JavaScript syntax validation of the PAC.</li></ul> | <ul><li>DHCPv6, BOOTP/PXE y servicio DHCP para varias subredes.</li><li>Integración con LDAP, actualizaciones DNS mediante RFC 2136 y anuncio de dominios de búsqueda mediante la opción DHCP 119.</li><li>Opciones DHCP independientes para cada host o clase. Las direcciones de servidores DNS, el dominio local y la URL WPAD son comunes a la subred configurada.</li><li>Configuración de las interfaces de red del servidor más allá de la IPv4 LAN, enrutamiento o conmutación entre routers, y gestión de reglas de firewall o políticas de acceso del proxy. Las ACL de DHCP regulan la asignación de direcciones, no el tráfico de red.</li><li>Regeneración automática del PAC durante --update, despliegue HTTPS del servidor PAC y validación de la sintaxis JavaScript del PAC.</li></ul> |

## ISC-DHCP-SERVER VS PYDHCP

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <b>Legend:</b> ✅ same behaviour · ⚠️ works, with a difference · ⛔ not implemented
    </td>
    <td style="width: 50%; vertical-align: top;">
      <b>Leyenda:</b> ✅ mismo comportamiento · ⚠️ funciona, con una diferencia · ⛔ no implementado
    </td>
  </tr>
</table>

### Protocol and architecture

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| DHCPv4 (RFC 2131) over UDP 67/68 | ✅ | Python daemon, same protocol | Demonio Python, mismo protocolo |
| DHCPv6 | ⛔ | IPv4 only | Solo IPv4 |
| Multiple interfaces | ⛔ | Single interface, set in `INTERFACESv4` | Interfaz única, definida en `INTERFACESv4` |
| BOOTP / PXE | ⛔ | Packets are padded to the BOOTP minimum for protocol compliance, but BOOTP clients are not served | PyDHCP completa los paquetes hasta el tamaño mínimo de BOOTP, pero no atiende a clientes BOOTP |
| DHCP relay agents | ⛔ | No legitimate use without multi-segment support. `giaddr`/`hops` are parsed only to close a spoofing hole | PyDHCP no ofrece servicio de relay. Lee `giaddr` y `hops` para detectar y descartar paquetes de relay falsificados |
| Clients whose `chaddr` differs from the frame source MAC | ⛔ | Dropped and logged: closes a spoofing hole | PyDHCP descarta y registra los paquetes si la MAC de `chaddr` no coincide con la MAC de origen Ethernet |
| LDAP backend | ⛔ | Host reservations live in `pydhcpd.conf`, or in the `mac-*.txt` lists that `pyleases.sh` turns into reservations | Las reservas de host viven en `pydhcpd.conf`, o en las listas `mac-*.txt` que `pyleases.sh` convierte en reservas |
| DDNS | ⛔ | No RFC 2136 updates; the core/pydns.py component publishes local records in Unbound | Sin actualizaciones RFC 2136; el componente core/pydns.py publica registros locales en Unbound |
| `client-updates` / `deny client-updates` | ⛔ | Depends on DDNS plus the client FQDN option, neither implemented | Depende de DDNS y de la opción FQDN del cliente, ninguna implementada |

### Directives

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| `authoritative;` | ✅ | pydhcpd's default, accepted for compatibility | Es el valor por defecto de pydhcpd, se acepta por compatibilidad |
| `not authoritative;` | ✅ | The only way to disable authoritative mode | Única forma de desactivar el modo autoritativo |
| `server-identifier IP;` | ✅ | Mandatory: the daemon refuses to start without it | Obligatoria: el demonio no arranca sin ella |
| `cleanup-interval N;` | ✅ | Seconds between expired-lease sweeps | Segundos entre barridos de concesiones expiradas |
| `abandon-lease-time N;` | ✅ | Seconds an IP is held out of the pool after a DHCPDECLINE or a `ping-check` conflict | Segundos que una IP queda fuera del pool tras un DHCPDECLINE o un conflicto de `ping-check` |
| `deny duplicates;` | ✅ | Re-offers the MAC's existing pool lease on DISCOVER while the first pool admitting that MAC contains it | Al recibir DISCOVER, vuelve a ofrecer la concesión vigente del pool si pertenece al primer pool que admite esa MAC |
| `deny declines;` | ✅ | Ignores DHCPDECLINE messages | Ignora mensajes DHCPDECLINE |
| `ping-check true\|false;` | ✅ | Enabled by default in the shipped config, same as isc | Activado por defecto en la configuración que se entrega, igual que en isc |
| `ping-timeout N;` | ✅ | Seconds to wait for the ICMP reply before sending the OFFER | Segundos de espera de la respuesta ICMP antes de enviar el OFFER |
| `subnet ... { pool { ... } }` | ✅ | Several `pool { }` blocks per subnet are accepted | Se aceptan varios bloques `pool { }` por subred |
| `host NAME { hardware ethernet MAC; fixed-address IP; }` | ✅ | `fixed-address` validated at config load and on `SIGHUP` | `fixed-address` se valida al cargar la configuración y en cada `SIGHUP` |
| `class` / `subclass` / `deny members of` | ✅ | Any class name is accepted, not just `blockdhcp` | Se acepta cualquier nombre de clase, no solo `blockdhcp` |
| `allow\|deny unknown-clients`, `known-clients` | ✅ | Pool-level admission rules | Reglas de admisión a nivel de pool |
| `min-lease-time`, `default-lease-time`, `max-lease-time` | ✅ | Validated together (`0 < min <= default <= max`), at subnet and pool level | Se validan en conjunto (`0 < min <= default <= max`), a nivel de subred y de pool |
| `option routers` | ⚠️ | Accepts a comma-separated list but uses only the first address; the rest are ignored with a notice. No failover between routers | Acepta varias direcciones separadas por comas, pero entrega solo la primera e informa que ignora las demás. No cambia automáticamente a otro router si el primero falla |
| `option broadcast-address` | ✅ | Served as option 28 | Se entrega como opción 28 |
| `option domain-name-servers` | ✅ | Comma-separated list, all served | Lista separada por comas, se entregan todas |
| `option wpad ...;` | ✅ | Option 252. The daemon serves it whenever the directive is present in `pydhcpd.conf`; `WPAD_ENABLED` in `pydhcp.env` decides whether `tools/pyleases.sh` writes it when it regenerates the config | Opción 252. El demonio la entrega siempre que la directiva esté en `pydhcpd.conf`; `WPAD_ENABLED` en `pydhcp.env` decide si `tools/pyleases.sh` la escribe al regenerar la configuración |
| `one-lease-per-client` | ⚠️ | Always enforced; one MAC can hold only one pool lease at a time | Se aplica siempre: cada MAC puede tener una sola concesión del pool a la vez |
| `option domain-name` | ✅ | Quoted local domain, sent through option 15 | Dominio local entre comillas, enviado mediante la opción 15 |
| `option domain-search` | ⛔ | Option 119 is not implemented | La opción 119 no está implementada |
| `option subnet-mask` override | ⛔ | The netmask sent always matches the `subnet ... netmask ...` declaration | La máscara enviada siempre coincide con la declaración `subnet ... netmask ...` |
| Per-host / per-class option scoping | ⛔ | Options declared at `subnet` level apply to every client uniformly | Las opciones declaradas a nivel `subnet` aplican a todos los clientes por igual |

### Files and paths

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| `/etc/dhcp/dhcpd.conf` | `/etc/pydhcp/core/pydhcpd.conf` | Similar syntax for the supported directives listed above | Sintaxis similar para las directivas admitidas indicadas arriba |
| `/var/lib/dhcp/dhcpd.leases` | `/etc/pydhcp/core/pydhcpd.leases` | Same format | Mismo formato |
| `/etc/default/isc-dhcp-server` | `/etc/pydhcp/pydhcp.env` | Bootstrap values, plus pydhcp's own extras | Valores iniciales de configuración, junto con otras variables propias de PyDHCP |
| `/run/dhcp-server/dhcpd.pid` | `/run/pydhcp/pydhcpd.pid` | Fixed path, not configurable | Ruta fija, no configurable |
| `/etc/systemd/system/isc-dhcp-server.service` | `/etc/systemd/system/pydhcpd.service` | The PyDHCP unit starts the daemon as `pydhcpd` with its two network capabilities | La unidad de PyDHCP inicia el demonio como `pydhcpd` con sus dos capacidades de red |
| `/etc/init.d/isc-dhcp-server` | `/etc/init.d/pydhcpd` | Compatible wrapper | Wrapper compatible |
| `/var/log/syslog` | `/var/log/pydhcp.log` | Writes directly to file, does not use syslog, so no `log-facility` directive is needed | Escribe directamente al archivo, no usa syslog, así que no hace falta la directiva `log-facility` |
| *(none)* | `pysetup.log` | Installer log, written in the directory containing `pysetup.sh` and rewritten on each run. Kept out of `/var/log/pydhcp.log` so install, update and remove runs never mix with daily operation | Log del instalador, escrito en el directorio que contiene `pysetup.sh` y reescrito en cada ejecución. Se mantiene fuera de `/var/log/pydhcp.log` para que las ejecuciones de instalación, actualización y desinstalación no se mezclen con la operación diaria |
| *(none)* | `pywebmin.log` | Webmin installer log beside `pywebmin.sh`, cleared after the root check on each run | Log del instalador Webmin junto a `pywebmin.sh`, vaciado tras comprobar root en cada ejecución |
| *(none)* | `pydnswebmin.log` | Installer log of the DNS lists module, beside `pydnswebmin.sh`, cleared on each run | Log del instalador del módulo de listas DNS, junto a `pydnswebmin.sh`, vaciado en cada ejecución |
| `/etc/logrotate.d/rsyslog` | `/etc/logrotate.d/pydhcp` | Weekly, one config for the whole project | Semanal, una sola configuración para todo el proyecto |
| `journalctl -u isc-dhcp-server` | `journalctl -u pydhcpd` | Both also reach journald through systemd | Ambos llegan además a journald a través de systemd |

### Commands

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| `systemctl start\|stop\|restart\|status isc-dhcp-server` | `systemctl start\|stop\|restart\|status pydhcpd` | Same verbs, same behaviour | Mismos verbos, mismo comportamiento |
| `service isc-dhcp-server start\|stop\|restart\|status` | `service pydhcpd start\|stop\|restart\|status` | Goes through the `init.d` wrapper, which delegates to `systemctl` when systemd is the active init | Pasa por el wrapper de `init.d`, que delega en `systemctl` cuando systemd es el init activo |
| `dhcpd -t -cf /etc/dhcp/dhcpd.conf` | `pydhcpd.py -t -cf /etc/pydhcp/core/pydhcpd.conf` | Config syntax test | Prueba de sintaxis de la configuración |

### Log output

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| `DHCPREQUEST for 192.168.0.50 (192.168.0.2) from aa:bb:cc:dd:ee:ff via enpXsX`<br>`DHCPACK on 192.168.0.50 to aa:bb:cc:dd:ee:ff (FOO) via enpXsX` | `REQUEST aa:bb:cc:dd:ee:ff FOO`<br>`ACK aa:bb:cc:dd:ee:ff → 192.168.0.50 lease 2592000s` | Authorized client with static IP (renewal) | Cliente autorizado con dirección IP fija (renovación) |
| `DHCPDISCOVER from bb:cc:dd:ee:ff:aa via enpXsX`<br>`DHCPOFFER on 192.168.0.230 to bb:cc:dd:ee:ff:aa (BAR) via enpXsX`<br>`DHCPREQUEST for 192.168.0.230 (192.168.0.2) from bb:cc:dd:ee:ff:aa (BAR) via enpXsX`<br>`DHCPACK on 192.168.0.230 to bb:cc:dd:ee:ff:aa (BAR) via enpXsX` | `DISCOVER bb:cc:dd:ee:ff:aa BAR`<br>`OFFER bb:cc:dd:ee:ff:aa → 192.168.0.230`<br>`REQUEST bb:cc:dd:ee:ff:aa BAR`<br>`ACK bb:cc:dd:ee:ff:aa → 192.168.0.230 lease 60s` | Unknown client entering the block pool | Cliente desconocido ingresando al pool de bloqueo |
| `DHCPDISCOVER from bb:cc:dd:ee:ff:aa via enpXsX: network 192.168.0.0/24: no free leases` | `DISCOVER bb:cc:dd:ee:ff:aa BAR`<br>`No IP for bb:cc:dd:ee:ff:aa -skip` | Pool exhausted | Pool agotado |
| `DHCPDISCOVER from bb:cc:dd:ee:ff:aa via enpXsX: network 192.168.0.0/24: no free leases` | `DISCOVER bb:cc:dd:ee:ff:aa BAR`<br>`Blocked bb:cc:dd:ee:ff:aa -skip` | Blocked client — `isc-dhcp-server` reports it as a full pool | Cliente bloqueado — `isc-dhcp-server` lo reporta como pool lleno |

> A pool with `deny members of "blockdhcp"` becomes invisible to that class, so `isc-dhcp-server` sees no lease available and logs the same message as a genuinely full pool. `pydhcpd` logs the real cause: `Blocked` or `No IP`.
>
> Un pool con `deny members of "blockdhcp"` se vuelve invisible para esa clase, así que `isc-dhcp-server` no ve ninguna concesión disponible y escribe el mismo mensaje que un pool genuinamente lleno. `pydhcpd` registra la causa real: `Blocked` o `No IP`.

### Authoritative behaviour

| Configuration | Description | Descripción |
|---|---|---|
| `authoritative;` | Enables authoritative behavior; also the PyDHCP default when neither directive is present | Activa el modo autoritativo. PyDHCP también lo utiliza cuando faltan ambas directivas |
| `not authoritative;` | Disables authoritative behavior | Desactiva el modo autoritativo |
| REQUEST selecting another server | PyDHCP ignores a REQUEST whose server identifier names another server, including in authoritative mode | PyDHCP ignora un REQUEST que identifica a otro servidor, incluso en modo autoritativo |
| REQUEST for an unavailable address | PyDHCP can send NAK in authoritative mode. In non-authoritative mode it stays silent | PyDHCP puede responder NAK en modo autoritativo. En modo no autoritativo guarda silencio |

> When migrating, explicitly use `not authoritative;` if this server must remain non-authoritative. PyDHCP handles the requests addressed to this server.
>
> Durante la migración, añada `not authoritative;` si necesita conservar el modo no autoritativo. PyDHCP atiende las solicitudes dirigidas a este servidor.

### Pool leases per client

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP keeps at most one active pool lease per MAC. When it grants a new pool address, it removes any different pool lease held by that MAC. This behavior is always enabled.
    </td>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP conserva como máximo una concesión activa del pool por MAC. Al conceder otra dirección del pool, elimina la concesión anterior de esa MAC. Este comportamiento está siempre activo.
    </td>
  </tr>
</table>

### WPAD/PAC option scoping

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP stores one WPAD URL for the configured subnet. It sends that URL to every client receiving an OFFER or ACK, including an ACK for INFORM. <code>WPAD_ENABLED</code> controls the configuration generator; the daemon reads the resulting <code>option wpad</code> directive.
    </td>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP conserva una URL WPAD para la subred configurada. La entrega a todos los clientes que reciben OFFER o ACK, incluido el ACK de INFORM. <code>WPAD_ENABLED</code> controla el generador. El demonio lee la directiva <code>option wpad</code> resultante.
    </td>
  </tr>
</table>

#### External filtering

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      A firewall can restrict access to the PAC server, but PyDHCP will still advertise the same URL. A client that cannot download the PAC cannot execute its <code>DIRECT</code> fallback. Its behavior then depends on its own proxy settings. Configure these rules in the firewall.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Un firewall puede restringir el acceso al servidor PAC, pero PyDHCP seguirá anunciando la misma URL. Un cliente que no pueda descargar el PAC tampoco podrá ejecutar su alternativa <code>DIRECT</code>. Su comportamiento dependerá de su configuración de proxy. Configure esas reglas en el firewall.
    </td>
  </tr>
</table>

### Improvements over isc-dhcp-server

| isc-dhcp-server | pydhcp | Description | Descripción |
|---|---|---|---|
| ⛔ | ✅ | Per-MAC allocation rate limit: 5 allocations per minute per MAC | Límite de asignación por MAC: 5 asignaciones por minuto y por MAC |
| ⛔ | ✅ | DISCOVER reservations: a DISCOVER earns a 30s in-memory reservation, rather than a full lease; many different MACs can still exhaust the pool | Reservas por DISCOVER: un DISCOVER obtiene una reserva en memoria de 30s, en lugar de una concesión completa; muchas MAC distintas todavía pueden agotar el pool |
| ⛔ | ✅ | Lease cleanup at startup: malformed entries and already-expired leases are removed from the leases file, and the cleaned file is written back to disk | Limpieza de concesiones al arrancar: las entradas malformadas y las concesiones ya vencidas se eliminan del archivo, y el archivo limpio se vuelve a escribir en disco |
| ⛔ | ✅ | ACL automation: `pyleases.sh` rebuilds `pydhcpd.conf` from MAC lists | Automatización de ACL: `pyleases.sh` reconstruye `pydhcpd.conf` desde listas de MAC |

## HOW IT WORKS

---

### Rate limiting

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      By default, each MAC can obtain five new allocations within a sliding 60-second window. Renewing the same IP does not consume this limit. Once reached, further new allocations are rejected until earlier entries leave the window. Configure <code>RATE_LIMIT_MAX</code> and <code>RATE_LIMIT_WINDOW_SECONDS</code> in <code>pydhcp.env</code>. Restart the daemon after changing them.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Por defecto, cada MAC puede obtener cinco asignaciones nuevas durante una ventana móvil de 60 segundos. Renovar la misma IP no consume este límite. Al alcanzarlo, se rechazan nuevas asignaciones hasta que venzan las entradas anteriores. Configure <code>RATE_LIMIT_MAX</code> y <code>RATE_LIMIT_WINDOW_SECONDS</code> en <code>pydhcp.env</code>. Reinicie el demonio después de modificarlas.
    </td>
  </tr>
</table>

#### Known limitation

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The allocation limit applies separately to each MAC. Different MACs have independent counters. A client using changing MAC addresses can still exhaust the available addresses. DISCOVER reservations expire after 30 seconds by default; that limits their duration, not the number of different clients.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El límite de asignación se aplica por separado a cada MAC. Cada MAC tiene un contador independiente. Un cliente que cambie su MAC todavía puede agotar las direcciones disponibles. Las reservas DISCOVER vencen a los 30 segundos por defecto. Esto limita su duración, no la cantidad de clientes distintos.
    </td>
  </tr>
</table>

### Update checks

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Updates project code, the systemd unit, administrative tools, log rotation and cron. Checks source files and destinations, creates a backup and pauses affected processes before replacing files.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Actualiza el código, la unidad systemd, las herramientas, la rotación de registros y cron. Comprueba los archivos y destinos, crea un respaldo y pausa los procesos afectados antes del reemplazo.
    </td>
  </tr>
</table>

| Step | Description | Descripción |
|---|---|---|
| Before copying | The installer checks all required source files and destinations, write access, available space, immutable attributes and relevant locks. | El instalador comprueba todos los orígenes y destinos, escritura, espacio disponible, atributos inmutables y bloqueos relevantes. |
| Backup | The installer invokes `pybk.sh`. If `pybk.sh` fails, the installer aborts before pausing consumers or replacing files, and reports the error. | El instalador invoca `pybk.sh`. Si `pybk.sh` falla, el instalador aborta antes de pausar procesos o reemplazar archivos, y registra el error. |
| Pause | The installer pauses its cron file and stops affected services and daemons. It verifies they have stopped and waits for running jobs before replacing files. If a pause fails before any replacement, the installer attempts to resume the previous consumers and schedule. | El instalador pausa su archivo cron y detiene los servicios y demonios afectados. Comprueba su detención y espera que terminen las tareas en ejecución antes de reemplazar archivos. Si falla una pausa antes de reemplazar archivos, el instalador intenta reanudar los procesos y la programación anteriores. |
| Copy | The installer repeats the checks immediately before copying. It verifies every replacement and its file contents. If a replacement fails, it aborts and leaves consumers paused. The backup remains available for manual recovery. The paused schedule remains at `/etc/cron.d/pydhcp.update-disabled`. | El instalador repite las comprobaciones inmediatamente antes de copiar. Comprueba cada reemplazo y el contenido copiado. Si falla un reemplazo, aborta y deja los procesos pausados. El respaldo queda disponible para recuperación manual. La programación pausada permanece en `/etc/cron.d/pydhcp.update-disabled`. |
| Finish | The installer regenerates its complete cron file and resumes the consumers that were active. It writes `done` only after successful completion. | El instalador regenera su archivo cron completo y reanuda los procesos que estaban activos. Escribe `done` únicamente si termina correctamente. |

### Installer file handling

| File | `--update` | `--uninstall` | Description | Descripción |
|---|---|---|---|---|
| `pydhcpd.py` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `pydns.py` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `pydhcp-dns.service` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `pydhcp-dns.path` | ✅ | ✅ | Overwritten, enabled and started on update; removed on uninstall | Se sobrescribe, se habilita y se inicia al actualizar; se elimina al desinstalar |
| `pydhcp-dns.timer` | ✅ | ✅ | Overwritten, enabled and started on update; removed on uninstall | Se sobrescribe, se habilita y se inicia al actualizar; se elimina al desinstalar |
| `pydhcpd.service` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `init.d/pydhcpd` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `tools/pybk.sh` | ✅ | ✅ | Overwritten on update; removed on uninstall, after its cron entry | Se sobrescribe al actualizar; se elimina al desinstalar, después de su entrada de cron |
| `tools/pyleases.sh` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `tools/pydhcpenv.sh` | ✅ | ✅ | Overwritten on update; removed on uninstall | Se sobrescribe al actualizar; se elimina al desinstalar |
| `tools/pywebmin.sh` | ✅ | ✅ | Overwritten on update; removed on uninstall, which also uninstalls the Webmin module if installed | Se sobrescribe al actualizar; se elimina al desinstalar, y también desinstala el módulo Webmin si existe |
| `tools/pydnswebmin.sh` | ✅ | ✅ | Overwritten on update; removed on uninstall, which also uninstalls the DNS lists module if installed | Se sobrescribe al actualizar; se elimina al desinstalar, y también desinstala el módulo de listas DNS si existe |
| `blockdns.conf`, `allowdns.conf` | ⛔ | ✅ | Created if missing; existing lists are preserved on update; removed on uninstall, after the backup | Se crean si faltan; las listas existentes se conservan al actualizar; se eliminan al desinstalar, después del respaldo |
| `pydhcpd.conf` | ⛔ | ✅ | Preserved on update; removed on uninstall | Se conserva al actualizar; se elimina al desinstalar |
| `pydhcpd.leases` | ⛔ | ✅ | Preserved on update; removed on uninstall | Se conserva al actualizar; se elimina al desinstalar |
| `pydhcp.env` | ⛔ | ✅ | Preserved on update; removed on uninstall | Se conserva al actualizar; se elimina al desinstalar |
| `/var/log/pydhcp.log` | ⛔ | ✅ | Shared by the daemon, `tools/pyleases.sh` and `tools/pybk.sh`; `pysetup.sh` only creates it, and `pyleases.sh` recreates it if it is missing. Preserved on update; removed on uninstall | Lo comparten el demonio, `tools/pyleases.sh` y `tools/pybk.sh`; `pysetup.sh` solo lo crea, y `pyleases.sh` lo vuelve a crear si falta. Se conserva al actualizar; se elimina al desinstalar |
| `/etc/scr/serviceswatch.sh` | ✅ | ⛔ | Shared services watchdog. Replaced on update; kept on uninstall | Vigilante compartido de servicios. Se reemplaza al actualizar; se conserva al desinstalar |
| `/etc/logrotate.d/pydhcp` | ✅ | ✅ | Policy rewritten on update; removed on uninstall | La política se reescribe al actualizar; se elimina al desinstalar |
| System user and group `pydhcpd` | ⛔ | ✅ | Preserved on update; removed on uninstall | Se conservan al actualizar; se eliminan al desinstalar |
| `/etc/pydhcp/acl/blockdhcp.txt` | ⛔ | ⛔ | pydhcp's own block list. Preserved on update, with owner and mode repaired; preserved on uninstall | Lista de bloqueo propia de pydhcp. Se conserva al actualizar, con propietario y permisos reparados; se conserva al desinstalar |
| `core/pydhcpd.conf.webmin.bak` | ⛔ | ✅ | Webmin rollback copy. Preserved on update; removed on uninstall | Copia de restauración de Webmin. Se conserva al actualizar; se elimina al desinstalar |
| `/etc/bak/` | ⛔ | ⛔ | Project backups written by `tools/pybk.sh`. Always preserved | Respaldos del proyecto escritos por `tools/pybk.sh`. Siempre se conservan |
| `/etc/acl/` | ⛔ | ⛔ | Administrator's own ACL lists. Preserved on update, with owner and mode of the folder and `mac-*.txt` repaired; preserved on uninstall | Listas ACL del administrador. Se conservan al actualizar, con propietario y permisos de la carpeta y de `mac-*.txt` reparados; se conservan al desinstalar |
| `/var/www/wpad/wpad.pac` | ⛔ | ✅ | Preserved on update; removed on uninstall | Se conserva al actualizar; se elimina al desinstalar |
| `wpad.conf` and its `Listen` line | ⛔ | ✅ | Apache site and its `Listen` line in `ports.conf`. Preserved on update; removed on uninstall | Sitio de Apache y su línea `Listen` en `ports.conf`. Se conservan al actualizar; se eliminan al desinstalar |
| APT packages | ✅ | ⛔ | Installer packages. Missing ones are installed on update; Apache packages are installed only by `--install` when WPAD is chosen. Preserved on uninstall, except Unbound if you choose to remove it | Paquetes del instalador. Los que faltan se instalan al actualizar; los de Apache solo los instala `--install` si se elige WPAD. Se conservan al desinstalar, salvo Unbound si eliges eliminarlo |

> ✅ the action changes the item: it overwrites, rewrites, installs or removes it. ⛔ the action keeps its content.
>
> ✅ la acción modifica el elemento: lo sobrescribe, lo reescribe, lo instala o lo elimina. ⛔ la acción conserva su contenido.

> `/etc/acl` is never touched by `--uninstall`. It holds the administrator's own `mac-*.txt` lists, edited by hand, which `pydhcp` may or may not use depending on whether the optional `tools/pyleases.sh` tool is ever run — `pysetup.sh` creates the directory regardless, so uninstalling the daemon does not assume that data is safe to discard.
>
> `/etc/acl` permanece intacto al ejecutar `--uninstall`. Allí se guardan las listas `mac-*.txt` del administrador. `pydhcp` solo las utiliza si se ejecuta la herramienta opcional `tools/pyleases.sh`. Como `pysetup.sh` crea ese directorio, la desinstalación no elimina esos datos.
>
> `--uninstall` removes the project and keeps the APT packages, because other projects and the system may share them. Unbound is the exception: it asks whether to remove it with its configuration. Enter keeps it.
>
> `--uninstall` elimina el proyecto y conserva los paquetes APT, porque otros proyectos y el sistema pueden compartirlos. Unbound es la excepción: pregunta si lo elimina junto con su configuración. Enter lo conserva.

> `blockdhcp.txt` is a different case: it is `pydhcp`'s own list, written only by `pyleases.sh` and not edited manually. It is stored under `/etc/pydhcp/acl/`, separate from the administrator's lists in `/etc/acl/`. No installer ever removes `/etc/acl`, because access control lists outlive the project that reads them, so `--uninstall` leaves it in place.
>
> `blockdhcp.txt` es un caso distinto: es la lista propia de `pydhcp`, escrita solo por `pyleases.sh` y no se edita manualmente. Se guarda en `/etc/pydhcp/acl/`, separada de las listas del administrador en `/etc/acl/`. Ningún instalador elimina `/etc/acl`, porque las listas de control de acceso sobreviven al proyecto que las lee, así que `--uninstall` la conserva.

### Daily operation

```bash
# Edit the daemon configuration | Editar la configuración del demonio
sudo nano /etc/pydhcp/core/pydhcpd.conf

# Check the configuration | Comprobar la configuración
sudo /etc/pydhcp/core/pydhcpd.py -t -cf /etc/pydhcp/core/pydhcpd.conf

# Reload configuration | Recargar la configuración
sudo systemctl reload pydhcpd

# Restart after changing daemon bootstrap or performance settings in pydhcp.env
# Reiniciar tras cambiar valores de arranque o rendimiento en pydhcp.env
sudo systemctl restart pydhcpd

# Check service and leases | Consultar el servicio y las concesiones
sudo systemctl status pydhcpd
sudo cat /etc/pydhcp/core/pydhcpd.leases

# Follow logs | Consultar los registros en tiempo real
sudo journalctl -u pydhcpd -f
sudo tail -f /var/log/pydhcp.log
```

#### Configuration reload

| Action | Description | Descripción |
|---|---|---|
| `reload` | Reads and applies `pydhcpd.conf` again | Vuelve a leer y aplica `pydhcpd.conf` |
| `restart` | Loads daemon startup and performance settings from `pydhcp.env` | Carga los ajustes de arranque y rendimiento del demonio desde `pydhcp.env` |
| Changed ranges | Removes lease records whose addresses fall outside the configured pools and static reservations | Elimina los registros de concesiones cuyas direcciones quedan fuera de los pools y reservas estáticas configurados |

### Config

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Before selecting the LAN, the installer aborts if <code>bind9</code>, <code>pdns-recursor</code>, <code>isc-dhcp-server</code>, <code>kea-dhcp4-server</code> or <code>udhcpd</code> is installed, or if UDP 67 is in use. It warns if <code>dnsmasq</code> is installed. It also warns, without aborting, if the WPAD port (TCP 18800) is in use. The installer lists the interfaces with an UP link and a global IPv4 address and asks which one is the LAN, even when there is only one. If that LAN has several IPv4 addresses, it asks which one to use. Enter does not select any option; an empty or invalid answer repeats the question. It shows the selected IPv4 settings and asks whether to keep them, or asks for a new static IPv4 and netmask. It then aborts if another DNS server uses port 53 on <code>127.0.0.1</code>, on that LAN IPv4 or on all addresses; <code>systemd-resolved</code> and an existing Unbound do not count. The installer calculates subnet, mask and broadcast from its actual prefix. It then asks for the pool range, DNS1/DNS2 upstream servers, local domain, cleanup interval and optional WPAD deployment. DHCP advertises the selected server IP as DNS.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Antes de seleccionar la LAN, el instalador aborta si están instalados <code>bind9</code>, <code>pdns-recursor</code>, <code>isc-dhcp-server</code>, <code>kea-dhcp4-server</code> o <code>udhcpd</code>, o si UDP 67 está en uso. Avisa si <code>dnsmasq</code> está instalado. También avisa, sin abortar, si el puerto de WPAD (TCP 18800) está en uso. El instalador enumera las interfaces con enlace UP e IPv4 global y pregunta cuál es la LAN, incluso si solo hay una. Si esa LAN tiene varias IPv4, pregunta cuál utilizar. Enter no selecciona ninguna opción; una respuesta vacía o inválida repite la pregunta. Muestra la configuración IPv4 elegida y pregunta si la conserva, o solicita una nueva IPv4 estática y su máscara. Después aborta si otro servidor DNS usa el puerto 53 en <code>127.0.0.1</code>, en esa IPv4 LAN o en todas las direcciones; <code>systemd-resolved</code> y un Unbound existente no cuentan. Calcula subred, máscara y difusión desde su prefijo real. Después solicita el rango del pool, DNS1/DNS2 externos, dominio local, intervalo de limpieza y despliegue opcional de WPAD. DHCP anuncia la IP seleccionada del servidor como DNS.
    </td>
  </tr>
</table>

> Another installer may supply `PYDHCP_LAN_IFACE` and `PYDHCP_SERVER_IP` for an existing, eligible LAN interface and IPv4 address. It may also supply `PYDHCP_SQUID_PORT` to select the port used in the PAC.
>
> Otro instalador puede proporcionar `PYDHCP_LAN_IFACE` y `PYDHCP_SERVER_IP` para una interfaz LAN y una IPv4 existentes y válidas. También puede proporcionar `PYDHCP_SQUID_PORT` para seleccionar el puerto utilizado en el PAC.

#### Configuration files

| File | Description | Descripción |
|-------------|-------------|------|
| `/etc/pydhcp/core/pydhcpd.conf` | Main configuration file | Archivo de configuración principal |
| `/etc/pydhcp/core/pydhcpd.leases` | Active leases database | Base de datos de concesiones activas |
| `/etc/pydhcp/pydhcp.env` | Shared settings: daemon paths, interface, user/group, network values, ACL paths, lease timers and WPAD/ping-check flags. `pysetup.sh` creates the file during installation; `tools/pyleases.sh` reads its required keys and stops if one is missing or invalid (see Key check) | Configuración compartida: rutas del demonio, interfaz, usuario/grupo, valores de red, rutas ACL, duración de las concesiones y opciones de WPAD/ping-check. `pysetup.sh` crea el archivo durante la instalación; `tools/pyleases.sh` lee las claves que necesita y se detiene si falta alguna o no es válida (ver Key check) |
| `/etc/systemd/system/pydhcpd.service` | systemd unit | Unidad systemd |
| `/etc/init.d/pydhcpd` | Legacy compatibility script for the `service` command; delegates to systemd when active | Script heredado compatible con `service`; delega en systemd cuando está activo |

#### Daemon startup settings

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The daemon reads these settings from <code>pydhcp.env</code> at startup. It reads DHCP options, lease durations and host reservations from <code>pydhcpd.conf</code>. Reloading the service rereads only that configuration file.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El demonio lee estos valores de <code>pydhcp.env</code> al arrancar. Obtiene las opciones DHCP, las duraciones de concesión y las reservas desde <code>pydhcpd.conf</code>. La recarga del servicio vuelve a leer únicamente ese archivo de configuración.
    </td>
  </tr>
</table>

| Variable | Description | Descripción |
|----------|--------------|-------------|
| `INTERFACESv4` | Interface `pydhcpd.py` listens on | Interfaz en la que escucha `pydhcpd.py` |
| `DAEMON_USER`, `DAEMON_GROUP` | Owner requested when the daemon rewrites its leases file. The systemd unit starts the process as `pydhcpd`; changing these keys does not change the unit’s user | Propietario solicitado al reescribir las concesiones. La unidad systemd inicia el proceso como `pydhcpd`. Cambiar estas claves no modifica el usuario de la unidad |
| `DHCPDv4_CONF` | Path to `pydhcpd.conf`, read at startup and on `SIGHUP`/`reload` | Ruta a `pydhcpd.conf`, leída al arrancar y en `SIGHUP`/`reload` |
| `DHCPDv4_BIN`, `DHCPDv4_SCRIPT` | Interpreter and script used by the init.d fallback. Webmin invokes `DHCPDv4_SCRIPT` directly for configuration checks. The systemd unit has its own fixed ExecStart | Intérprete y script utilizados por la alternativa de init.d. Webmin ejecuta directamente `DHCPDv4_SCRIPT` para comprobar la configuración. La unidad systemd tiene su propio ExecStart fijo |
| `PYDHCPD_LEASES` | Leases database path | Ruta de la base de datos de concesiones |

#### Performance settings

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The daemon reads these four values directly from <code>pydhcp.env</code> at startup. Their values are loaded from that file. Restart the daemon after changing them.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El demonio lee estos cuatro valores directamente de <code>pydhcp.env</code> al arrancar. Sus valores se cargan desde ese archivo. Reinicie el demonio después de modificarlos.
    </td>
  </tr>
</table>

| Variable | Description | Descripción |
|----------|--------------|-------------|
| `PING_CACHE_TTL_SECONDS` | Seconds a `ping-check` result (alive/dead) is cached before re-checking the same IP; default `120` | Segundos durante los que se conserva en caché el resultado de `ping-check` (activa/inactiva) antes de volver a comprobar la IP; valor predeterminado: `120` |
| `RATE_LIMIT_WINDOW_SECONDS`, `RATE_LIMIT_MAX` | Maximum new allocations per MAC within the configured window; defaults `60` seconds and `5` allocations. Different MACs have independent counters | Máximo de asignaciones nuevas por MAC durante el intervalo configurado. Valores predeterminados: `60` segundos y `5` asignaciones. Cada MAC tiene su propio contador |
| `RESERVATION_TTL_SECONDS` | Seconds a DISCOVER-only provisional reservation holds an IP before expiring, if no matching REQUEST follows; default `30` | Segundos durante los que una solicitud `DISCOVER` puede reservar provisionalmente una IP si no llega el `REQUEST` correspondiente; valor predeterminado: `30` |

> All four values above must be at least `1`. A value below `1` (for example `RATE_LIMIT_MAX=0`, which does not mean "unlimited") is rejected with a `WARNING` in the log and the default is used instead.
>
> Los cuatro valores anteriores deben ser como mínimo `1`. Un valor menor que `1` (por ejemplo, `RATE_LIMIT_MAX=0`, que no significa «sin límite») se rechaza con una advertencia (`WARNING`) en el registro y se usa el valor predeterminado.

#### Configuration generator settings

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The installer writes these values to <code>pydhcp.env</code>. Each <code>pyleases.sh</code> run uses them to generate <code>pydhcpd.conf</code>. The daemon reads the generated directives, not these keys. The generator checks its required keys without adding or changing them.
    </td>
    <td style="width: 50%; vertical-align: top;">
      El instalador escribe estos valores en <code>pydhcp.env</code>. Cada ejecución de <code>pyleases.sh</code> los utiliza para generar <code>pydhcpd.conf</code>. El demonio lee las directivas generadas, no estas claves. El generador comprueba las claves requeridas sin añadirlas ni modificarlas.
    </td>
  </tr>
</table>

| Variable | `pydhcpd.conf` directive it becomes | Description | Descripción |
|----------|--------------------------------------|--------------|-------------|
| `CLEANUP_INTERVAL` | `cleanup-interval` and pool lease timers | Cleanup interval and all three pool lease durations, in seconds; default `60` | Intervalo de limpieza y duración de los tres tiempos del pool, en segundos. Valor predeterminado: `60` |
| `AUTHORIZED_LEASE_TIME` | subnet `min`/`default`/`max-lease-time` | Lease duration for authorized/static clients in seconds; default `2592000` (30 days) | Duración de la concesión para clientes autorizados o estáticos, en segundos. Valor predeterminado: `2592000` (30 días) |
| `QUARANTINE_DURATION` | `abandon-lease-time` | Address quarantine duration; default `60` seconds | Duración de la cuarentena de una IP. Valor predeterminado: `60` segundos |
| `WPAD_ENABLED` | `option wpad ...;` | Enables the generated WPAD option when true and the URL probe succeeds | Activa la opción WPAD generada si vale `true` y la consulta de la URL termina correctamente |
| `WPAD_PORT` | Port in the `option wpad` URL | Advertised PAC port. Installation uses `18800`; changing this key does not reconfigure Apache | Puerto anunciado para el PAC. La instalación utiliza `18800`. Cambiar esta clave no reconfigura Apache |
| `PING_CHECK_ENABLED` | `ping-check` | Enables ICMP conflict checks; default `true` | Activa la comprobación ICMP de conflictos. Valor predeterminado: `true` |
| `PING_TIMEOUT_SECONDS` | `ping-timeout` | ICMP reply timeout; default `1` second | Tiempo de espera de la respuesta ICMP. Valor predeterminado: `1` segundo |
| `SERVER_IP` | `server-identifier`, `option routers` | Server's own IPv4 on the LAN interface | IPv4 del servidor en la interfaz LAN |
| `SERV_SUBNET`, `SERV_MASK` | `subnet ... netmask ...` | Network address and netmask of the LAN subnet | Dirección de red y máscara de la subred LAN |
| `SERV_BROADCAST` | `option broadcast-address` | Broadcast address of the LAN subnet | Dirección de broadcast de la subred LAN |
| `SERV_DNS` | `option domain-name-servers` | DNS servers handed to clients; accepts a comma-separated list | Servidores DNS que se entregan a los clientes; admite una lista separada por comas |
| `SERV_DOMAIN` | `option domain-name` | Required local domain; installation defaults to `home.arpa` | Dominio local obligatorio; la instalación propone `home.arpa` |
| `SERV_INI_RANGE_BLOCK`, `SERV_END_RANGE_BLOCK` | `range` of the block pool | First and last IPv4 of the pool reserved for clients that are not on a MAC list | Primera y última IPv4 del pool reservado para los clientes que no están en una lista MAC |
| `ACL_PATH`, `ACL_MAC_LIMITED`, `ACL_MAC_UNLIMITED` | `host` entries | Directory and files holding the administrator's MAC lists. `pyleases.sh` reads every `mac-*.txt` in that directory, not only those two files | Directorio y archivos con las listas MAC del administrador. `pyleases.sh` lee todos los `mac-*.txt` del directorio, no solo esos dos archivos |
| `ACL_DHCP_PATH`, `ACL_BLOCK_FILE` | `class blockdhcp` members | Directory and file holding pydhcp's own blocked-MAC list, written by `pyleases.sh` | Directorio y archivo con la lista de MAC bloqueadas propia de pydhcp, escrita por `pyleases.sh` |

> Every key in this table is verified by `pyleases.sh` before it rewrites `pydhcpd.conf`. `SERVER_IP`, `SERV_SUBNET`, `SERV_BROADCAST`, `SERV_INI_RANGE_BLOCK` and `SERV_END_RANGE_BLOCK` must parse as an IPv4 address, `SERV_MASK` as a netmask and `SERV_DNS` as an IPv4 list. See Key check.
>
> Todas las claves de esta tabla las verifica `pyleases.sh` antes de reescribir `pydhcpd.conf`. `SERVER_IP`, `SERV_SUBNET`, `SERV_BROADCAST`, `SERV_INI_RANGE_BLOCK` y `SERV_END_RANGE_BLOCK` deben ser direcciones IPv4 válidas, `SERV_MASK` una máscara y `SERV_DNS` una lista de IPv4. Ver «Key check».

#### ACL base directory

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>ACL_PATH</code> points to <code>/etc/acl</code>, and <code>ACL_DHCP_PATH</code> points to <code>/etc/pydhcp/acl</code>. The installer writes these paths in <code>pydhcp.env</code>.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>ACL_PATH</code> apunta a <code>/etc/acl</code> y <code>ACL_DHCP_PATH</code> apunta a <code>/etc/pydhcp/acl</code>. El instalador escribe estas rutas en <code>pydhcp.env</code>.
    </td>
  </tr>
</table>

#### Fixed values

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      These limits are constants defined in the daemon code.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Estos límites son constantes definidas en el código del demonio.
    </td>
  </tr>
</table>

| Value | Why it's fixed | Por qué es fijo |
|-------|-----------------|-------------------|
| DHCP packet workers (`32`) | Up to 32 workers process incoming packets concurrently | Hasta 32 hilos procesan paquetes entrantes en paralelo |
| DHCP packets in progress or queued (`256`) | The daemon drops incoming packets when all 256 slots are occupied | El demonio descarta los paquetes entrantes cuando las 256 plazas están ocupadas |
| Pending offers (`1024`) | When the table exceeds this limit, PyDHCP removes its oldest entry | Al superar el límite, PyDHCP elimina la entrada más antigua de la tabla |
| Maximum addresses per range (`65,536`) | Fixed limit imposed by PyDHCP to bound memory and CPU use; not an IPv4 limit. Each range exceeding the limit is rejected at config load or reload | Tope impuesto por PyDHCP para limitar el uso de memoria y CPU; no es un límite de IPv4. El demonio rechaza cada rango que supere el límite al cargar o recargar la configuración |
| Max DHCP option length (`255` bytes -- WPAD URL and other option values) | Each option written by this daemon has a one-byte length field. Longer WPAD URLs are rejected | Cada opción que escribe este demonio tiene un campo de longitud de un byte. Rechaza las URL WPAD mayores |
| Allocation round-robin counter wraparound (`2**16`) | Internal counter used when selecting among free addresses | Contador interno que participa en la selección de direcciones; su valor no se configura en los archivos de PyDHCP |
| Main-loop shutdown poll timeout (`5`s socket timeout) | Controls how fast a `systemctl stop` is noticed, not DHCP behavior (leases, OFFERs, etc.) | Determina cada cuánto el demonio comprueba si debe detenerse; no cambia la asignación de direcciones ni la duración de las concesiones |

### File ownership and permissions

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      The systemd unit runs the daemon as <code>pydhcpd</code>. It grants <code>CAP_NET_RAW</code> for raw sockets and ICMP, and <code>CAP_NET_BIND_SERVICE</code> for UDP 67. The following table describes the runtime directory created by systemd.
    </td>
    <td style="width: 50%; vertical-align: top;">
      La unidad systemd ejecuta el demonio como <code>pydhcpd</code>. Le concede <code>CAP_NET_RAW</code> para sockets raw e ICMP, y <code>CAP_NET_BIND_SERVICE</code> para UDP 67. La tabla describe el directorio de ejecución que crea systemd.
    </td>
  </tr>
</table>

| Path | Owner | Mode | Description | Descripción |
|---|---|---|---|---|
| `/run/pydhcp` | `pydhcpd:pydhcpd` | `755` | Runtime directory created by systemd, separate from the installation directory; contains the PID file | Directorio de ejecución creado por systemd, separado del directorio de instalación. Contiene el archivo PID |

```bash
sudo ls -ld /etc/pydhcp /etc/pydhcp/core /etc/pydhcp/tools /run/pydhcp
sudo ls -l /etc/pydhcp/core/ /etc/pydhcp/pydhcp.env /var/log/pydhcp.log
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Both <code>--install</code> and <code>--update</code> restore the defined ownership and modes. Existing configurations and leases retain their contents. Repairs are logged with <code>INFO: ... -fixed</code>. Unbound certificates and private keys retain their own permissions.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Tanto <code>--install</code> como <code>--update</code> restauran los propietarios y permisos definidos. Las configuraciones y concesiones existentes conservan su contenido. Las reparaciones se registran con <code>INFO: ... -fixed</code>. Los certificados y claves privadas de Unbound conservan sus permisos propios.
    </td>
  </tr>
</table>

| Path | Owner | Mode |
|---|---|---|
| `/etc/pydhcp`, `/etc/pydhcp/core` | `root:pydhcpd` | `1770` |
| `/etc/pydhcp/tools`, `/etc/unbound/unbound.conf.d` | `root:root` | `755` |
| `/etc/pydhcp/pydhcp.env`, `/etc/pydhcp/core/pydhcpd.conf` | `root:pydhcpd` | `640` |
| `/etc/pydhcp/core/pydhcpd.leases` | `pydhcpd:pydhcpd` | `640` |
| `forward.conf`, `blockdns.conf` and `allowdns.conf` in `/etc/unbound/unbound.conf.d`, `/etc/default/unbound` | `root:root` | `644` |
| `/var/lib/pydhcp-dns` | `root:root` | `700` |
| `/var/lib/pydhcp-dns/records.json`, `/var/lib/pydhcp-dns/publish.lock` | `root:root` | `600` |

### Operational details

| Topic | Description | Descripción |
|---|---|---|
| Service control | Use `systemctl`. On systemd hosts, the init.d script delegates to it. Finish one administrative operation before starting another | Utilice `systemctl`. En equipos con systemd, el script init.d delega en ese comando. Termine una operación administrativa antes de iniciar otra |
| UDP 67 | The daemon reserves UDP 67 without socket reuse. If occupied, startup fails. UDP 68 is the client port | El demonio reserva UDP 67 sin reutilizar el socket. Si está ocupado, no arranca. UDP 68 corresponde al cliente |
| Restart after failure | The unit uses `Restart=on-failure` and a five-second delay. Its start limit is ten attempts within 120 seconds | La unidad usa `Restart=on-failure` y espera cinco segundos entre intentos. Limita los arranques a diez intentos en 120 segundos |
| `ping-check` | Enabled in the supplied configuration. Before an OFFER, it checks new dynamic addresses with ICMP. It skips static reservations and the client’s current address. Four workers handle at most 64 pending checks; saturation sends the OFFER without a check | Está activo en la configuración incluida. Antes de un OFFER, comprueba por ICMP las direcciones dinámicas nuevas. Omite reservas estáticas y la dirección actual del cliente. Cuatro hilos atienden hasta 64 comprobaciones pendientes. Si se saturan, envía el OFFER sin comprobar |
| Ping timeout and cache | Default timeout: one second. Default cache: 120 seconds. If raw ICMP is denied, the daemon tries the system `ping` command | Tiempo de espera predeterminado: un segundo. Caché predeterminada: 120 segundos. Si se deniega ICMP raw, el demonio intenta utilizar el comando `ping` |
| BPF filter | The daemon attempts to filter DHCP frames in the kernel. If attachment fails, it logs `WARNING: BPF attach failed, userspace filter -fallback` and retains its userspace protocol and port checks | El demonio intenta filtrar las tramas DHCP en el kernel. Si falla, registra `WARNING: BPF attach failed, userspace filter -fallback` y conserva las comprobaciones de protocolo y puerto en su bucle de recepción |
| Cleanup | `cleanup-interval` schedules removal of expired records. Default: 60 seconds; values below five are raised to five. Address selection already excludes expired leases when checking whether an address is occupied | `cleanup-interval` programa la eliminación de registros vencidos. Su valor predeterminado es 60 segundos. Los valores inferiores a cinco se ajustan a cinco. La selección de direcciones ya ignora las concesiones vencidas al comprobar si una IP está ocupada |
| Pool lease duration | The supplied pool uses 60 seconds. The installer asks for `CLEANUP_INTERVAL` and uses it for cleanup and all three pool lease timers. The generator does the same. Manually managed configurations can set these directives separately | El pool incluido utiliza 60 segundos. El instalador solicita `CLEANUP_INTERVAL`. Lo utiliza para la limpieza y los tres tiempos del pool. El generador hace lo mismo. Una configuración manual permite ajustar esas directivas por separado |
| REQUEST without an IP | The daemon ignores a REQUEST that carries neither the requested IP (option 50) nor the current client IP (`ciaddr`), even if that client has an active lease. RFC 2131 requires one of them | El demonio ignora un REQUEST que no lleva la IP solicitada (opción 50) ni la IP actual del cliente (`ciaddr`), aunque ese cliente tenga una concesión activa. RFC 2131 exige una de ellas |
| Quarantine | `abandon-lease-time` defaults to 60 seconds. It excludes an address after a positive ping check or an accepted DECLINE. DECLINE is ignored in the supplied configuration because `deny declines;` is set | `abandon-lease-time` utiliza 60 segundos por defecto. Excluye una dirección tras una respuesta ICMP positiva o un DECLINE aceptado. La configuración incluida ignora DECLINE porque contiene `deny declines;` |
| Range limit | Each individual range is limited to 65,536 addresses. The daemon checks each range separately | Cada rango individual admite hasta 65 536 direcciones. El demonio comprueba cada rango por separado |

### WPAD/PAC

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      WPAD advertises the URL of a PAC file through DHCP option 252. The client downloads that file and uses its JavaScript function to choose a proxy or a direct connection. PyDHCP sends the URL in its DHCP responses. Client support and proxy settings determine whether the PAC is used.
    </td>
    <td style="width: 50%; vertical-align: top;">
      WPAD anuncia la URL de un archivo PAC mediante la opción DHCP 252. El cliente descarga ese archivo. Su función JavaScript elige entre un proxy y una conexión directa. PyDHCP entrega la URL en sus respuestas DHCP. Su uso depende del soporte y la configuración del cliente.
    </td>
  </tr>
</table>

| Operation | Description | Descripción |
|---|---|---|
| Installation | Optional. Enter accepts WPAD. Answer No to skip it. If setup cannot read the answer, installation stops. Uses TCP 18800. If WPAD is chosen, the installer aborts before deployment if `nginx`, `lighttpd` or `caddy` is installed, or if the port is in use | Es opcional. Enter acepta WPAD. Responda No para omitirlo. Si el instalador no puede leer la respuesta, la instalación se detiene. Utiliza TCP 18800. Si se elige WPAD, el instalador aborta antes del despliegue si están instalados `nginx`, `lighttpd` o `caddy`, o si el puerto está en uso |
| Apache preparation | Installs missing `apache2`, `apache2-bin`, `apache2-data`, `apache2-doc` and `apache2-utils`. Then always reinstalls `apache2-doc`. Enables `alias`, `mime` and the Apache service | Instala `apache2`, `apache2-bin`, `apache2-data`, `apache2-doc` y `apache2-utils` si faltan. Después siempre reinstala `apache2-doc`. Habilita `alias`, `mime` y el servicio Apache |
| Files | Writes `/var/www/wpad/wpad.pac`; installs and enables `/etc/apache2/sites-available/wpad.conf`; adds `Listen SERVER_IP:18800` when needed | Escribe `/var/www/wpad/wpad.pac`. Instala y habilita `/etc/apache2/sites-available/wpad.conf`. Añade `Listen SERVER_IP:18800` si hace falta |
| Startup | Tests Apache configuration, reloads Apache if active or starts it otherwise, then probes the PAC URL. A deployment failure aborts installation | Comprueba la configuración de Apache. Lo recarga si está activo o lo inicia si está detenido. Después consulta la URL PAC. Un fallo del despliegue detiene la instalación |
| PAC routing | With a successful Squid detection, plain host names, addresses matching `127.*` and the LAN use `DIRECT`. Other destinations use `PROXY SERVER_IP:PORT; DIRECT`. When Squid detection returns unavailable, the PAC returns `DIRECT` | Si la detección de Squid termina correctamente, los nombres simples, las direcciones `127.*` y la LAN utilizan `DIRECT`. Los demás destinos utilizan `PROXY SERVER_IP:PUERTO; DIRECT`. Si la detección indica que Squid está ausente o inaccesible, el PAC devuelve `DIRECT` |
| Squid port | Checks for `squid`, `squid-openssl` or `squid3`, the active `squid` service and a TCP listener on the LAN address or a wildcard address. The port comes from `PYDHCP_SQUID_PORT`, the first explicit `http_port` in squid.conf, or default `3128`. Intercept and tproxy entries are skipped | Comprueba un paquete `squid`, `squid-openssl` o `squid3`, el servicio `squid` activo y una escucha TCP en la dirección LAN o una dirección comodín. Obtiene el puerto de `PYDHCP_SQUID_PORT`, del primer `http_port` explícito de squid.conf o del valor predeterminado `3128`. Descarta las entradas intercept y tproxy |
| Proxy-port validation | When a Squid package is installed, an explicit `PYDHCP_SQUID_PORT` must be an integer from 1 to 65535. The installer checks it before preparing Apache or creating the PAC directory | Si hay un paquete Squid instalado, `PYDHCP_SQUID_PORT` debe ser un entero entre 1 y 65535. El instalador lo comprueba antes de preparar Apache o crear el directorio PAC |
| Failure cleanup | If WPAD setup fails, the installer attempts to remove the PAC directory, the WPAD site and matching Listen lines before aborting | Si falla la configuración de WPAD, el instalador intenta retirar el directorio PAC, el sitio WPAD y las líneas Listen correspondientes antes de terminar |
| Configuration generator | With `WPAD_ENABLED=true`, each `pyleases.sh` run probes `http://SERVER_IP:WPAD_PORT/wpad.pac`. A complete download with HTTP `200` enables the generated option. A failed probe leaves it commented and records a warning | Con `WPAD_ENABLED=true`, cada ejecución de `pyleases.sh` consulta `http://SERVER_IP:WPAD_PORT/wpad.pac`. Si la descarga termina correctamente con HTTP `200`, activa la opción generada. Si falla, deja la opción comentada y registra una advertencia |
| Probe validation | Requires a successful curl exit and HTTP `200`. HTTP `204` and `302` leave the generated option commented | Exige que curl termine correctamente y HTTP `200`. HTTP `204` y `302` dejan la opción generada comentada |
| Daemon | Reads `option wpad` from `pydhcpd.conf` and includes the same URL in its OFFER and ACK responses. The generator converts `WPAD_ENABLED` into the directive read by the daemon | Lee `option wpad` desde `pydhcpd.conf`. Incluye la misma URL en sus respuestas OFFER y ACK. El generador convierte `WPAD_ENABLED` en la directiva que lee el demonio |
| Update | `--update` preserves the PAC and Apache configuration created during installation | `--update` conserva el PAC y la configuración de Apache creados durante la instalación |
| Uninstall | Removes WPAD files and attempts to reload Apache. The current cleanup removes all matching Listen lines for port 18800, regardless of address or `WPAD_ENABLED` | Elimina los archivos WPAD e intenta recargar Apache. La limpieza actual elimina todas las líneas Listen del puerto 18800, sin distinguir la dirección ni `WPAD_ENABLED` |

#### Changing WPAD settings

| Setting | Description | Descripción |
|---|---|---|
| `WPAD_ENABLED` | If `pyleases.sh` manages the configuration, set the key to `false` in `pydhcp.env` and run that tool. It rebuilds the DHCP configuration and restarts the daemon. Apache continues serving the existing PAC | Si `pyleases.sh` administra la configuración, asigne `false` a la clave en `pydhcp.env` y ejecute esa herramienta. Reconstruye la configuración DHCP y reinicia el demonio. Apache continúa sirviendo el PAC existente |
| Manually managed configuration | Comment out the `option wpad` URL in `pydhcpd.conf`, then reload the daemon | Comente la URL `option wpad` en `pydhcpd.conf` y recargue el demonio |
| `WPAD_PORT` | Sets the port in the generated PAC URL. Configure that same port in Apache’s listener and VirtualHost. Installation uses port `18800` over HTTP | Define el puerto de la URL PAC generada. Configure ese mismo puerto en la escucha y el VirtualHost de Apache. La instalación utiliza el puerto `18800` mediante HTTP |

#### Checking the PAC

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Replace <code>SERVER_IP</code> and <code>WPAD_PORT</code> with the values in <code>pydhcp.env</code>. The default port is <code>18800</code>. The curl command shows the HTTP status; cat displays the PAC content. Also check the URL from a LAN client.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Sustituya <code>SERVER_IP</code> y <code>WPAD_PORT</code> por sus valores en <code>pydhcp.env</code>. El puerto predeterminado es <code>18800</code>. El comando curl muestra el estado HTTP. El comando cat muestra el contenido PAC. Compruebe también la URL desde un cliente LAN.
    </td>
  </tr>
</table>

```bash
curl -fsS --noproxy '*' --max-time 5 -o /dev/null \
  --write-out 'HTTP %{http_code}\n' 'http://SERVER_IP:WPAD_PORT/wpad.pac'
sudo cat /var/www/wpad/wpad.pac
```

### Tools

#### pydhcpenv.sh

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Shared Bash reader installed at <code>/etc/pydhcp/tools/pydhcpenv.sh</code>. Administrative tools load it with <code>source</code>. It reads <code>pydhcp.env</code> as literal key-value data. Write full paths such as <code>ACL_PATH=/etc/acl</code>. Load it from a consumer script.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Lector Bash compartido instalado en <code>/etc/pydhcp/tools/pydhcpenv.sh</code>. Las herramientas administrativas lo cargan mediante <code>source</code>. Lee <code>pydhcp.env</code> como datos literales. Escriba rutas completas, como <code>ACL_PATH=/etc/acl</code>. Cárguelo desde un script consumidor.
    </td>
  </tr>
</table>

#### pyleases

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>pyleases.sh</code> reads the leases database and ACL lists, removes unapproved leases from that database, rebuilds <code>pydhcpd.conf</code> and restarts the daemon. Immediately before replacing the configuration, it saves the previous file as <code>pydhcpd.conf.bak</code> for rollback. The updater preserves this copy and uninstall removes it. Run this optional tool manually to rebuild DHCP assignments.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>pyleases.sh</code> lee las concesiones y las listas ACL. Elimina de esa base las concesiones no autorizadas, reconstruye <code>pydhcpd.conf</code> y reinicia el demonio. Justo antes de reemplazar la configuración, guarda el archivo anterior como <code>pydhcpd.conf.bak</code> para poder restaurarlo. La actualización conserva esa copia y la desinstalación la elimina. Ejecute esta herramienta opcional manualmente para reconstruir las asignaciones DHCP.
    </td>
  </tr>
</table>

| Input | Description | Descripción |
|---|---|---|
| Administrator lists | Reads every `mac-*.txt` in `ACL_PATH`. Entry format: `a;MAC;IP;HOSTNAME;`. Comment the entire line as `#a;MAC;IP;HOSTNAME;` to disable it | Lee todos los archivos `mac-*.txt` de `ACL_PATH`. Formato: `a;MAC;IP;HOSTNAME;`. Para desactivar una entrada, comente la línea completa: `#a;MAC;IP;HOSTNAME;` |
| Blocked list | `ACL_BLOCK_FILE`, normally `/etc/pydhcp/acl/blockdhcp.txt`. It accepts active entries only; comments are discarded as malformed | `ACL_BLOCK_FILE`, normalmente `/etc/pydhcp/acl/blockdhcp.txt`. Solo admite entradas activas. Los comentarios se descartan por tener un formato inválido |
| List order | Before any processing, every `mac-*.txt` is sorted by IP and `blockdhcp.txt` by line, and lines repeated exactly are removed, logged as `INFO: <list>: N duplicate(s) removed -fixed`. A list already in order is not rewritten | Antes de cualquier procesamiento, cada `mac-*.txt` se ordena por IP y `blockdhcp.txt` por línea, y se eliminan las líneas repetidas de forma exacta, con el registro `INFO: <lista>: N duplicate(s) removed -fixed`. Una lista ya ordenada no se reescribe |
| Validation | Checks line format, duplicate values and active reservation addresses before stopping the daemon. Commented entries still count in duplicate detection | Comprueba el formato, los valores duplicados y las direcciones de reservas activas antes de detener el demonio. Las entradas comentadas también cuentan al buscar duplicados |
| Overlapping runs | Uses `/var/lock/pyleases.lock`. Waits up to ten seconds. If another run still holds the lock, it skips the work and exits with status 75 | Utiliza `/var/lock/pyleases.lock`. Espera hasta diez segundos. Si otra ejecución conserva el bloqueo, omite el trabajo y termina con código 75 |

```bash
sudo bash tools/pyleases.sh
```

##### ACL processing

| ACL | Description | Descripción |
|---|---|---|
| `mac-unlimited.txt`, `mac-limited.txt` | Administrator-maintained fixed reservations, processed like every `mac-*.txt` file. A malformed reservation or duplicate MAC, IP or hostname in these lists aborts the script | Reservas fijas mantenidas por el administrador, procesadas como cualquier archivo `mac-*.txt`. Una reserva mal formada o una MAC, IP o nombre duplicado en estas listas detiene el script |
| `#a;MAC;IP;HOSTNAME;` | A commented reservation is disabled. Its MAC is included in the generated blocked class | Una reserva comentada queda desactivada. Su MAC se incluye en la clase de bloqueo generada |
| `blockdhcp.txt` | `pyleases.sh` adds unapproved clients to this list and removes their lease records from the server’s database. After the rebuild, these MACs are denied new pool leases. Clients keep their configured addresses until their DHCP state changes. Invalid list entries are removed | `pyleases.sh` añade los clientes no autorizados a esta lista y elimina sus concesiones de la base del servidor. Tras reconstruir la configuración, esas MAC quedan bloqueadas para nuevas concesiones del pool. Cada cliente conserva su dirección hasta que cambie su estado DHCP. Las entradas inválidas se eliminan de la lista |

```text
2026-11-13 12:00:00 INFO: blockdhcp.txt: malformed line 1; removed -fixed
```

##### Configuration rebuilding and updates

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>pysetup.sh --update</code> replaces project code and preserves <code>pydhcpd.conf</code> and <code>pydhcp.env</code>. It first calls <code>pybk.sh</code>. Local edits to scripts are replaced during an update.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>pysetup.sh --update</code> reemplaza el código del proyecto. Conserva <code>pydhcpd.conf</code> y <code>pydhcp.env</code>. Antes ejecuta <code>pybk.sh</code>. La actualización reemplaza las ediciones locales de los scripts.
    </td>
  </tr>
</table>

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Each <code>pyleases.sh</code> run generates one pool, the blocked class and fixed reservations from its configured inputs. The generated file replaces the previous configuration, including manually added pools, classes and directives.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Cada ejecución de <code>pyleases.sh</code> genera un pool, la clase bloqueada y las reservas fijas desde sus entradas configuradas. El archivo generado reemplaza la configuración anterior, incluidos los pools, clases y directivas añadidos manualmente.
    </td>
  </tr>
</table>

> **⚠️ WARNING -- Generated DHCP configuration:** If you manage `pydhcpd.conf` manually, or another project manages it, such as uhm with `uhmleases.sh`, do not run `pyleases.sh`: it replaces the complete file and discards the other entries.
>
> **⚠️ WARNING -- Configuración DHCP generada:** Si administra `pydhcpd.conf` manualmente, o lo gestiona otro proyecto, como uhm con `uhmleases.sh`, no ejecute `pyleases.sh`: reemplaza el archivo completo y descarta las demás entradas.

#### pybk

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Creates <code>pybk_&lt;TIMESTAMP&gt;.zip</code> in <code>BACKUP_DIR</code>, which must be <code>/etc/bak/pydhcp</code>. It includes the installation tree, administrator MAC lists, pydhcp's blocked-MAC list, systemd units (<code>pydhcpd</code>, <code>pydhcp-dns</code>), Unbound configuration (<code>/etc/unbound</code>, <code>/etc/default/unbound</code>), DNS state (<code>/var/lib/pydhcp-dns</code>), init.d script, logrotate configuration, cron file and Webmin module. It also includes existing WPAD files and Apache’s <code>ports.conf</code>. Missing paths are skipped. The archive uses paths relative to <code>/</code>. It reads <code>BACKUP_DIR</code> from <code>pydhcp.env</code>. Any other value aborts before anything is created, written or deleted. The directory is exclusive to <code>pybk.sh</code>. After publishing the archive, the script deletes entries whose names do not match <code>pybk_YYYYMMDD_HHMMSS.zip</code> and keeps the three most recent archives.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Crea <code>pybk_&lt;TIMESTAMP&gt;.zip</code> en <code>BACKUP_DIR</code>, que debe ser <code>/etc/bak/pydhcp</code>. Incluye la instalación, las listas MAC del administrador, la lista de MAC bloqueadas de pydhcp, las unidades systemd (<code>pydhcpd</code>, <code>pydhcp-dns</code>), la configuración de Unbound (<code>/etc/unbound</code>, <code>/etc/default/unbound</code>), el estado DNS (<code>/var/lib/pydhcp-dns</code>), el script init.d, logrotate, cron y el módulo Webmin. También incluye los archivos WPAD existentes y <code>ports.conf</code> de Apache. Omite las rutas ausentes. El comprimido utiliza rutas relativas a <code>/</code>. Lee <code>BACKUP_DIR</code> de <code>pydhcp.env</code>. Cualquier otro valor aborta antes de crear, escribir o borrar nada. El directorio es exclusivo de <code>pybk.sh</code>. Tras publicar el comprimido, el script elimina las entradas cuyo nombre no coincida con <code>pybk_YYYYMMDD_HHMMSS.zip</code> y conserva los tres comprimidos más recientes.
    </td>
  </tr>
</table>

| Command | Description | Descripción |
|---|---|---|
| `sudo bash tools/pybk.sh` | Create a backup now | Crear una copia ahora |
| `sudo bash tools/pybk.sh --install` | Register the `@monthly` cron entry | Registrar la entrada mensual en cron |
| `sudo bash tools/pybk.sh --uninstall` | Remove the cron entry, keeping the archives | Quitar la entrada de cron, conservando los comprimidos |
| `sudo bash tools/pybk.sh --restore` | Restore a backup chosen from the list | Restaurar una copia elegida de la lista |

> `BACKUP_DIR` must be `/etc/bak/pydhcp`. Do not store other files there, because `pybk.sh` deletes them.
>
> `BACKUP_DIR` debe ser `/etc/bak/pydhcp`. No guarde otros archivos ahí, porque `pybk.sh` los elimina.

##### Restore

| Description | Descripción |
|---|---|
| **Steps**. `--restore` lists the backups by date and asks you to choose one; Enter cancels. It shows what it replaces and asks you to type `RESTORE`. It then makes a new backup and stops if that fails. PyDHCP must be installed. It works even if `pydhcp.env` is missing or damaged. | **Pasos**. `--restore` lista las copias por fecha y pide elegir una; Enter cancela. Muestra lo que reemplaza y pide escribir `RESTORE`. Después crea una copia nueva y se detiene si falla. PyDHCP debe estar instalado. Funciona aunque `pydhcp.env` falte o esté dañado. |
| **Restored**. `/etc/pydhcp`, the `mac-*.txt` lists of `ACL_PATH`, the systemd units, the init.d script, the logrotate and cron files, `forward.conf`, both DNS lists and `/etc/default/unbound`. Other projects that read the `mac-*.txt` lists also see the change. | **Se restaura**. `/etc/pydhcp`, las listas `mac-*.txt` de `ACL_PATH`, las unidades systemd, el script init.d, los archivos de logrotate y cron, `forward.conf`, las dos listas DNS y `/etc/default/unbound`. Otros proyectos que leen las listas `mac-*.txt` también ven el cambio. |
| **Only if installed now**. WPAD and the Webmin module. Otherwise they are skipped and reported. | **Solo si están instalados ahora**. WPAD y el módulo de Webmin. Si no, se omiten y se informa. |
| **Not restored**. `pybk.sh`, the rest of `/etc/unbound`, the DNS state and Apache's `ports.conf`. The current leases are kept; those in the backup are used only if the current list is empty. Files that exist now and are not in the backup are kept. WPAD keeps its current port, even if the backup has another one. | **No se restaura**. `pybk.sh`, el resto de `/etc/unbound`, el estado DNS y `ports.conf` de Apache. Se conservan las concesiones actuales; las de la copia solo se usan si la lista actual está vacía. Los archivos que existen hoy y no están en la copia se conservan. WPAD conserva su puerto actual, aunque la copia tenga otro. |
| **Refused**. A damaged backup, one with unexpected files, one whose `pydhcp.env` is invalid or has another `BACKUP_DIR`, or one whose `SERVER_IP` is not on its `INTERFACESv4` interface on this server. | **Se rechaza**. Una copia dañada, una con archivos inesperados, una cuyo `pydhcp.env` es inválido o tiene otro `BACKUP_DIR`, o una cuya `SERVER_IP` no está en su interfaz `INTERFACESv4` en este servidor. |
| **Interruption**. DHCP stops for a few seconds. If the restore fails after that, the message says what to do: repeat it, or choose a known good backup. After a failed restore the chosen backup is kept, so there can be more than three until the next one that ends well. | **Interrupción**. DHCP se detiene unos segundos. Si la restauración falla después, el mensaje indica qué hacer: repetirla o elegir una copia que haya funcionado. Tras una restauración fallida se conserva la copia elegida; puede haber más de tres hasta la siguiente que termine bien. |
| **After a failed update**. A failed `pysetup.sh --update` leaves the project cron file paused. `--restore` activates it again. Choose a backup made before the failure: one made during the pause does not include the cron file. `--restore` does not run while `pysetup.sh` is running. | **Después de una actualización fallida**. Un `pysetup.sh --update` fallido deja en pausa el archivo cron del proyecto. `--restore` lo activa de nuevo. Elija una copia anterior al fallo: una hecha durante la pausa no incluye el archivo cron. `--restore` no se ejecuta mientras `pysetup.sh` esté en marcha. |

> If uhm manages `pydhcpd.conf`, the restored file stays in use until `uhmleases.sh` generates it again.
>
> Si uhm gestiona `pydhcpd.conf`, el archivo restaurado se usa hasta que `uhmleases.sh` lo genere de nuevo.

##### Backup Contents

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This project uses two kinds of backup, distinguished by what is copied and its purpose.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Este proyecto crea dos tipos de copia de seguridad, según qué se copia y su propósito.
    </td>
  </tr>
</table>

| Description | Descripción |
|---|---|
| <b>Project backup</b>. It is a copy of the installation paths listed by <code>pybk.sh</code>, intended for the administrator. It is stored in <code>BACKUP_DIR</code>, which must be <code>/etc/bak/pydhcp</code>; its name carries a timestamp and up to 3 copies are kept. Only <code>pybk.sh</code> creates one. When present, it also includes <code>/var/www/wpad</code>, the available and enabled <code>wpad.conf</code> site paths, and Apache's <code>ports.conf</code>. Symbolic links are stored as links. The archive includes the <code>mac-*.txt</code> lists of <code>ACL_PATH</code> (<code>/etc/acl</code> by default) and <code>/etc/pydhcp/acl</code>. | <b>Copia de seguridad del proyecto</b>. Es una copia de las rutas de instalación que enumera <code>pybk.sh</code>, destinada al administrador. Se guarda en <code>BACKUP_DIR</code>, que debe ser <code>/etc/bak/pydhcp</code>. Incluye la fecha y hora en el nombre y conserva hasta tres archivos. Solo <code>pybk.sh</code> crea esta copia. También incluye, cuando existen, <code>/var/www/wpad</code>, las rutas de <code>wpad.conf</code> en sitios disponibles y habilitados, y <code>ports.conf</code> de Apache. Los enlaces simbólicos se guardan como enlaces. El comprimido incluye las listas <code>mac-*.txt</code> de <code>ACL_PATH</code> (<code>/etc/acl</code> por defecto) y <code>/etc/pydhcp/acl</code>. |
| <b>Routine-operation backup</b>. It is the copy a script takes of one specific file right before modifying it, so the change can be undone. It is stored next to the original file, as <code>&lt;file&gt;.bak</code>, and only one copy is kept. The installer does not replace an existing <code>.bak</code>; <code>pyleases.sh</code> does replace <code>pydhcpd.conf.bak</code> on every change. | <b>Copia previa a una modificación</b>. Antes de modificar un archivo, algunos scripts guardan una copia junto al original, con la extensión <code>.bak</code>. Se conserva una sola copia. El instalador no reemplaza un <code>.bak</code> que ya existe; <code>pyleases.sh</code> sí reemplaza <code>pydhcpd.conf.bak</code> en cada cambio. |

#### pywebmin

[![pywebmin](./img/pywebmin.png)](https://www.maravento.com/)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>pywebmin.sh</strong> — Optional installer for a PyDHCP module for Webmin. Provides a web interface to manage the pydhcpd daemon: service control (start/stop/restart/reload), active leases table, and configuration file editor. Requires Webmin: if it is missing, <code>--install</code> asks whether to install it.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>pywebmin.sh</strong> — Instalador opcional de un módulo PyDHCP para Webmin. Ofrece una interfaz web para administrar el servicio <code>pydhcpd</code>: iniciarlo, detenerlo, reiniciarlo o recargar su configuración; consultar las concesiones activas y editar el archivo de configuración. Requiere Webmin: si falta, <code>--install</code> pregunta si desea instalarlo.
    </td>
  </tr>
</table>

##### Features

| Feature | Description | Descripción |
|---------|--------------|-------------|
| **Installer messages** | The installer prints its messages to the terminal and writes them to `pywebmin.log`, beside the script. | El instalador muestra sus mensajes en la terminal y los escribe en `pywebmin.log`, junto al script. |
| **Service control** | Buttons to start, stop, restart or reload the `pydhcpd` service. | Botones para iniciar, detener, reiniciar o recargar el servicio `pydhcpd`. |
| **Active leases table** | Shows each active lease's IP address, MAC address, hostname, expiry and binding state. | Muestra la IP, la dirección MAC, el nombre de host, la fecha de expiración y el estado de cada concesión activa. |
| **Config editor** | Edits `pydhcpd.conf` in the browser and validates it with `pydhcpd.py -t -cf` before saving. Changes with syntax errors are rejected. Before replacing the file, it creates a backup as `pydhcpd.conf.webmin.bak`. If the file or the backup cannot be written in full, it shows an error and keeps the current configuration. Reload the daemon after saving. | Permite editar `pydhcpd.conf` desde el navegador y valida la sintaxis con `pydhcpd.py -t -cf` antes de guardar. Rechaza los cambios si hay errores. Antes de reemplazar el archivo, crea el respaldo `pydhcpd.conf.webmin.bak`. Si el archivo o el respaldo no se escriben completos, muestra un error y conserva la configuración actual. Recargue el demonio después de guardar. |
| **State indicators** | Color-coded states: Active (`#d4edda`/`#155724`), Inactive (`#f8d7da`/`#721c24`), Unknown (`#e2e3e5`/`#383d41`), Warning (`#fff3cd`/`#856404`). | Estados con colores: Activo (`#d4edda`/`#155724`), Inactivo (`#f8d7da`/`#721c24`), Desconocido (`#e2e3e5`/`#383d41`), Advertencia (`#fff3cd`/`#856404`). |

```bash
# Install | Instalar
sudo bash tools/pywebmin.sh --install

# Uninstall | Desinstalar
sudo bash tools/pywebmin.sh --uninstall
```

> Requires a local user with sudo access; install aborts if none is found. Access is granted to the Webmin `root` account and to that user. For any other Webmin user, grant it from **Webmin → Webmin Users**.
>
> Requiere un usuario local con sudo; la instalación aborta si no se encuentra ninguno. El acceso se concede a la cuenta `root` de Webmin y a ese usuario. Para cualquier otro usuario de Webmin, concederlo desde **Webmin → Webmin Users**.

#### pydnswebmin

[![pydnswebmin](./img/pydnswebmin.png)](https://www.maravento.com/)

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>pydnswebmin.sh</strong> — Optional installer for a Webmin module that shows what the Unbound blocklist and allowlist do, and edits both. Requires Webmin: if it is missing, <code>--install</code> asks whether to install it.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>pydnswebmin.sh</strong> — Instalador opcional de un módulo de Webmin que muestra qué hacen las listas negra y blanca de Unbound, y permite editarlas. Requiere Webmin: si falta, <code>--install</code> pregunta si desea instalarlo.
    </td>
  </tr>
</table>

| Feature | Description | Descripción |
|---------|--------------|-------------|
| **Status** | Shows whether Unbound is active and how many domains each list has. | Muestra si Unbound está activo y cuántos dominios tiene cada lista. |
| **Activity by domain** | Blocked and allowed queries of the last 24 hours, with the number of clients and the last query. A domain no longer in the list shows only `Removed`. | Consultas bloqueadas y permitidas en las últimas 24 horas, con la cantidad de equipos y la última consulta. Un dominio que ya no está en la lista muestra solo `Quitado`. |
| **Latest queries** | The latest 100 queries that matched a list: time, client IP, requested domain and list entry. | Las últimas 100 consultas que coincidieron con una lista: hora, IP del equipo, dominio pedido y entrada de la lista. |
| **Show all queries** | Switch, off by default. While it is on, Unbound records every DNS query and the panel shows the latest 100, also those that match no list, with their result. Reloading or restarting Unbound turns it off. | Interruptor, apagado por defecto. Mientras está encendido, Unbound registra todas las consultas DNS y el panel muestra las últimas 100, también las que no coinciden con ninguna lista, con su resultado. Recargar o reiniciar Unbound lo apaga. |
| **List editor** | Checks each line and validates the list with `unbound-checkconf` before saving. It keeps the previous list as `.webmin.bak`, restores it if Unbound rejects the configuration, and reloads Unbound. | Revisa cada línea y valida la lista con `unbound-checkconf` antes de guardar. Conserva la lista anterior como `.webmin.bak`, la restaura si Unbound rechaza la configuración, y recarga Unbound. |

```bash
# Install | Instalar
sudo bash tools/pydnswebmin.sh --install

# Uninstall | Desinstalar
sudo bash tools/pydnswebmin.sh --uninstall
```

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      With <b>Show all queries</b> on, each query shows one result.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Con <b>Ver todas las consultas</b> encendido, cada consulta muestra un resultado.
    </td>
  </tr>
</table>

| Result | Description | Descripción |
|--------|-------------|-------------|
| `Answered` | The DNS answered. | `Respondida`: el DNS respondió. |
| `Blocked` | The blocklist blocked it. | `Bloqueado`: la bloqueó la lista negra. |
| `Removed` | The blocklist blocked it, but the domain is no longer in the list. | `Quitado`: la bloqueó la lista negra, pero el dominio ya no está en ella. |
| `Not found` | The name does not exist, or the upstream DNS blocked it. | `No existe`: el nombre no existe, o lo bloqueó el DNS externo. |
| `Failed` | The DNS could not answer. | `Fallida`: el DNS no pudo responder. |

```bash
# Follow the queries live, with the switch on | Seguir las consultas en vivo, con el interruptor encendido
sudo journalctl -f -u unbound
```

> The panel is not live: it shows the latest 100 queries at the moment the page loads. Press **Refresh** to see newer ones. On a busy network, 100 queries may cover only a few seconds; the rest stay in the system log.
>
> El panel no es en vivo: muestra las últimas 100 consultas del momento en que se carga la página. Pulsa **Actualizar** para ver las nuevas. En una red con mucho uso, 100 consultas pueden cubrir solo unos segundos; las demás quedan en el registro del sistema.

> Turn on **Show all queries** only while you investigate: the system log grows quickly and stores the names each client requests. Turning it off does not delete what was recorded. It shows DNS queries, not traffic, pages or protocols.
>
> Enciende **Ver todas las consultas** solo mientras investigas: el registro del sistema crece rápido y guarda los nombres que pide cada equipo. Apagarlo no borra lo registrado. Muestra consultas DNS, no tráfico, páginas ni protocolos.

### serviceswatch

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <code>serviceswatch.sh</code> restarts stopped services. It is shared by PyDHCP, Proxymon, SMBStack and UHM, and a server has only one copy in <code>/etc/scr/</code>. Cron runs it every minute.<br><br>For PyDHCP it checks <code>pydhcpd</code>, <code>unbound</code>, <code>pydhcp-dns.path</code>, <code>pydhcp-dns.timer</code> and <code>apache2</code>. It leaves <code>pydhcpd</code> alone while <code>pyleases.sh</code> reloads it. It ignores services that are missing or disabled.<br><br>If a restart fails, it waits ten minutes before trying that service again. It does nothing while a project update is in progress.<br><br>Everything it finds goes to <code>/var/log/serviceswatch.log</code>. To receive its <code>WARNING:</code> and <code>ERROR:</code> lines on your phone, and the <code>INFO: ... -up</code> ones that report a service running again, answer yes when the installation asks. It generates an <a href="https://ntfy.sh">ntfy</a> topic of its own, shows it and saves it in <code>/etc/scr/serviceswatch.topic</code>. Subscribe to it in the ntfy app. Anyone who knows the topic can read the alerts. The same alert is not repeated within one hour. If there is no connection, it is sent when it returns. The question is asked only once per server. To answer it again, delete that file and run <code>sudo bash /etc/scr/serviceswatch.sh --install</code>. Updating keeps the file.<br><br>The installer downloads it from <a href="https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/serviceswatch.sh">vault</a>. Both the installation and <code>--update</code> replace it with the current version. Uninstalling the project keeps it. If the download fails, the installer warns and continues; run <code>--update</code> later to get it. <code>sudo bash /etc/scr/serviceswatch.sh --uninstall</code> removes it only when none of the four projects remains.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>serviceswatch.sh</code> levanta los servicios detenidos. Lo comparten PyDHCP, Proxymon, SMBStack y UHM, y un servidor tiene una sola copia en <code>/etc/scr/</code>. Cron lo ejecuta cada minuto.<br><br>Para PyDHCP revisa <code>pydhcpd</code>, <code>unbound</code>, <code>pydhcp-dns.path</code>, <code>pydhcp-dns.timer</code> y <code>apache2</code>. No toca <code>pydhcpd</code> mientras <code>pyleases.sh</code> lo recarga. Ignora los servicios que no existen o están deshabilitados.<br><br>Si un reinicio falla, espera diez minutos antes de volver a intentarlo con ese servicio. No hace nada mientras se actualiza un proyecto.<br><br>Todo lo que encuentra va a <code>/var/log/serviceswatch.log</code>. Para recibir sus líneas <code>WARNING:</code> y <code>ERROR:</code> en el teléfono, y las <code>INFO: ... -up</code> que informan que un servicio volvió a funcionar, responda que sí cuando la instalación lo pregunte. Genera un canal propio de <a href="https://ntfy.sh">ntfy</a>, lo muestra y lo guarda en <code>/etc/scr/serviceswatch.topic</code>. Suscríbase a él en la aplicación ntfy. Quien conozca el canal puede leer los avisos. Un mismo aviso no se repite hasta pasada una hora. Si no hay conexión, se envía cuando vuelve. La pregunta se hace una sola vez por servidor. Para responderla de nuevo, borre ese archivo y ejecute <code>sudo bash /etc/scr/serviceswatch.sh --install</code>. Al actualizar se conserva.<br><br>El instalador lo descarga de <a href="https://raw.githubusercontent.com/maravento/vault/master/scripts/bash/serviceswatch.sh">vault</a>. Tanto la instalación como <code>--update</code> lo reemplazan por la versión actual. Al desinstalar el proyecto se conserva. Si la descarga falla, el instalador avisa y continúa; ejecute <code>--update</code> después para obtenerlo. <code>sudo bash /etc/scr/serviceswatch.sh --uninstall</code> lo quita solo cuando no queda ninguno de los cuatro proyectos.
    </td>
  </tr>
</table>

```text
# /var/log/serviceswatch.log
2026-12-16 11:08:01 WARNING: pydhcpd is down -alert
2026-12-16 11:08:02 INFO: pydhcpd restarted -up
```

> To stop a service for maintenance, disable it too: `sudo systemctl disable --now pydhcpd`. Otherwise it starts again within a minute.
>
> Para detener un servicio por mantenimiento, deshabilítalo también: `sudo systemctl disable --now pydhcpd`. De lo contrario, vuelve a arrancar en un minuto.

### Rogue DHCP defense

| Description | Descripción |
|---|---|
| **Authoritative mode.** Can reject a request for an address this daemon cannot grant. PyDHCP discards a REQUEST that selects another server | **Modo autoritativo.** Puede rechazar una dirección que este demonio no pueda conceder. PyDHCP descarta un REQUEST que selecciona otro servidor |
| **DHCP Snooping.** Filters unauthorized DHCP responses at the switch | **DHCP Snooping.** Filtra las respuestas DHCP no autorizadas en el switch |

> Configure DHCP Snooping on the switch.
>
> Configure DHCP Snooping en el switch.

### DHCP Iptables Rules

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP requires only LAN. The LAN rules below allow it to assign addresses to clients. The optional WAN rules apply only when the host also obtains its own address from an upstream DHCP server. Replace <code>$lan</code> and, if applicable, <code>$wan</code> before running these manual examples; they are not keys created by pydhcp.
    </td>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP solo requiere LAN. Las reglas LAN siguientes permiten asignar direcciones a los clientes. Las reglas WAN opcionales aplican únicamente cuando el equipo también obtiene su dirección de un servidor DHCP ascendente. Sustituye <code>$lan</code> y, si corresponde, <code>$wan</code> antes de ejecutar estos ejemplos manuales; no son claves creadas por pydhcp.
    </td>
  </tr>
</table>

```bash
# WAN — DHCP client (server requests an IP from an upstream DHCP server)
iptables -A OUTPUT -o $wan -p udp --sport 68 --dport 67 -j ACCEPT
iptables -A INPUT  -i $wan -p udp --sport 67 --dport 68 -j ACCEPT

# LAN — DHCP server (server assigns IPs to local clients)
iptables -A INPUT  -i $lan -p udp --sport 68 --dport 67 -j ACCEPT
iptables -A OUTPUT -o $lan -p udp --sport 67 --dport 68 -j ACCEPT
```

### Logs

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      pydhcpd writes logs directly to <code>/var/log/pydhcp.log</code>. The daemon, <code>tools/pyleases.sh</code> and <code>tools/pybk.sh</code> append to this file, under one <code>weekly</code> rotation (<code>/etc/logrotate.d/pydhcp</code>). The path is fixed. Before each start, the service recreates the file if missing and restores its owner and mode. The installer writes to <code>pysetup.log</code> in its own directory and clears it at startup. The Webmin installer similarly writes to <code>pywebmin.log</code> beside its script.
    </td>
    <td style="width: 50%; vertical-align: top;">
      <code>pydhcpd</code> escribe directamente en <code>/var/log/pydhcp.log</code>. El demonio, <code>tools/pyleases.sh</code> y <code>tools/pybk.sh</code> escriben en ese mismo archivo. <code>logrotate</code> lo rota cada semana según <code>/etc/logrotate.d/pydhcp</code>. La ruta es fija. Antes de cada arranque, el servicio crea el archivo si falta y restaura su dueño y permisos. El instalador escribe en <code>pysetup.log</code>, junto al script, y lo vacía al inicio. El instalador Webmin escribe también su propio <code>pywebmin.log</code> junto al script.
    </td>
  </tr>
</table>

> Project log: `/var/log/pydhcp.log`. Installation and update configure weekly rotation in `/etc/logrotate.d/pydhcp`, keeping seven previous files plus the active log. Compression starts on the next rotation. Empty logs are not rotated; missing logs are tolerated. Squid and Apache keep their own policies.
>
> Log del proyecto: `/var/log/pydhcp.log`. La instalación y la actualización configuran rotación semanal en `/etc/logrotate.d/pydhcp`. Se conservan siete archivos anteriores y el activo. La compresión comienza en la siguiente rotación. Los logs vacíos no se rotan; los ausentes se toleran. Squid y Apache conservan sus propias políticas.

#### Log format

| Element | Description | Descripción |
|---|---|---|
| `ERROR:` | Failures that abort a script, prevent the daemon from starting or stop it | Fallos que detienen un script, impiden arrancar el demonio o lo detienen |
| `WARNING:` | Conditions requiring review while an operation continues or uses a fallback | Situaciones que requieren revisión mientras una operación continúa o utiliza una alternativa |
| `INFO:` | Service activity, lease operations, skipped packets, automatic repairs and start and end markers | Actividad del servicio, operaciones de concesiones, paquetes descartados, reparaciones automáticas y marcas de inicio y cierre |

#### Key check

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      After reading <code>pydhcp.env</code>, <code>pyleases.sh</code> checks its 24 required keys. It reports a missing line as <code>missing line</code>, an empty value as <code>not set</code>, and a malformed value as <code>invalid &lt;type&gt;</code>. It collects key errors, writes one warning per key, then aborts with one error summary. The installer and administrator maintain those keys.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Después de leer <code>pydhcp.env</code>, <code>pyleases.sh</code> comprueba sus 24 claves requeridas. Informa una línea ausente como <code>missing line</code>, un valor vacío como <code>not set</code> y un formato incorrecto como <code>invalid &lt;type&gt;</code>. Reúne los errores de claves. Registra una advertencia por clave y termina con un resumen de error. El instalador y el administrador mantienen esas claves.
    </td>
  </tr>
</table>

```text
2026-11-01 10:00:00 WARNING: DAEMON_USER not set -alert
2026-11-01 10:00:00 WARNING: SERVER_IP invalid IPv4 -alert
2026-11-01 10:00:00 ERROR: 2 key(s) invalid in pydhcp.env -abort
```

#### Lease request diagnostics

| Log example | Meaning | Significado |
|---|---|---|
| `INFO: REQUEST 02:00:00:00:00:01 ignored: not authoritative` | The requested IP differs from the static reservation or the pending offer. The non-authoritative server stays silent. The MAC identifies the client. | La IP solicitada difiere de la reserva fija o de la oferta pendiente. El servidor no autoritativo guarda silencio. La MAC identifica al cliente. |
| `INFO: REQUEST from 02:00:00:00:00:01 no ciaddr -skip` | The client did not indicate any IP. The server does not reply. If the client has a pool lease, it is not renewed and expires on time. | El cliente no indicó ninguna IP. El servidor no responde. Si el cliente tiene una concesión del pool, no se renueva y vence a su hora. |
| `INFO: NAK 02:00:00:00:00:01 Requested IP differs from offer` | The server rejects an IP different from its offer. | El servidor rechaza una IP diferente de la ofrecida. |
| `INFO: NAK 02:00:00:00:00:01 Not authorized for this IP` | The authoritative server rejects an IP different from the static reservation. | El servidor autoritativo rechaza una IP diferente de la reserva fija. |

#### Daemon errors

| Log | Cause | Causa |
|---|---|---|
| `ERROR: pydhcpd already running -abort` | Another pydhcpd instance holds the PID lock | Otra instancia de pydhcpd tiene el bloqueo del PID |
| `ERROR: No interface defined (INTERFACESv4) -abort` | `INTERFACESv4` is empty in `pydhcp.env` | `INTERFACESv4` está vacía en `pydhcp.env` |
| `ERROR: Interface <IFACE> missing -abort` | The interface in `INTERFACESv4` does not exist on this host | La interfaz de `INTERFACESv4` no existe en este equipo |
| `ERROR: absent.conf file not found -abort` | The configured file is missing. Startup aborts. | El archivo configurado no existe. El arranque se detiene. |
| `ERROR: [1/2] host 02:00:00:00:00:01`<br>`ERROR: [2/2] invalid IP 999.999.999.999 -abort` | A static reservation contains an invalid IPv4 address. The first line identifies the MAC; the second gives the cause and aborts startup. | Una reserva fija contiene una dirección IPv4 inválida. La primera línea identifica la MAC; la segunda muestra la causa y detiene el arranque. |
| `ERROR: DNS servers: 64 configured, max 63 -abort` | More than 63 DNS servers are configured. Startup aborts. | Hay más de 63 servidores DNS configurados. El arranque se detiene. |
| `ERROR: [1/2] pool lease-time 61/60/60`<br>`ERROR: [2/2] require 0<min<=default<=max<2^32 -abort` | Pool lease times violate the minimum, default and maximum bounds. Startup aborts. | Los tiempos del pool incumplen los límites mínimo, predeterminado y máximo. El arranque se detiene. |
| `ERROR: server-identifier missing in config -abort` | `pydhcpd.conf` has no `server-identifier` | `pydhcpd.conf` no tiene `server-identifier` |
| `ERROR: cannot decode pydhcpd.conf -abort`<br>`WARNING: cannot decode pydhcpd.conf -fallback` | The daemon cannot decode the configuration file. Startup and `-t` exit with status 1. A failed reload keeps the previous configuration | El demonio no puede decodificar la configuración. El arranque y `-t` terminan con código 1. Si falla la recarga, sigue activa la configuración anterior |
| `ERROR: HOST must be lowercase -abort`<br>`WARNING: HOST must be lowercase -fallback` | `pydhcpd.conf` has a directive with uppercase letters. The message names the word. Startup aborts. On reload, the previous configuration stays. MAC addresses and host names accept uppercase letters | `pydhcpd.conf` tiene una directiva con mayúsculas. El mensaje indica la palabra. El arranque se detiene. Al recargar, se mantiene la configuración anterior. Las direcciones MAC y los nombres de host admiten mayúsculas |
| `ERROR: pydhcpd.leases: No space left on device -abort` | Disk full. Without saving leases no client gets an IP, so the daemon stops. Checked at startup and on every cleanup cycle | Disco lleno. Sin guardar concesiones ningún cliente recibe IP, así que el demonio se detiene. Se comprueba al arrancar y en cada ciclo de limpieza |
| `ERROR: pydhcpd.leases: Read-only file system -abort` | Disk mounted read-only. Same check and same stop | Disco montado como solo lectura. Misma comprobación y misma parada |
| `ERROR: pydhcpd.leases: Permission denied -abort` | The daemon cannot write in `/etc/pydhcp/core`. Same check and same stop | El demonio no puede escribir en `/etc/pydhcp/core`. Misma comprobación y misma parada |
| `ERROR: No interface configured -abort` | The server has no interface when it starts listening | El servidor no tiene interfaz al empezar a escuchar |
| `ERROR: UDP port 67 occupied -abort` | Another DHCP server is using UDP 67 | Otro servidor DHCP está usando UDP 67 |
| `ERROR: Cannot bind UDP port 67 -abort` | UDP 67 cannot be opened for another reason | UDP 67 no se puede abrir por otro motivo |
| `ERROR: Interface <IFACE> lost -abort` | The LAN interface was removed while the daemon was running. systemd restarts the daemon | La interfaz LAN se eliminó con el demonio en marcha. systemd reinicia el demonio |
| `ERROR: Raw socket failed on <IFACE> -abort` | The daemon cannot open the interface to read packets | El demonio no puede abrir la interfaz para leer paquetes |
| `WARNING: [1/2] cannot open /var/log/pydhcp.log`<br>`WARNING: [2/2] logging to stdout only -alert` | The log file cannot be opened. Messages go only to the journal | No se puede abrir el log. Los mensajes van solo al journal |
| `WARNING: cannot reopen pydhcp.log -alert` | On reload, the log file cannot be opened. The daemon keeps running and messages go to the journal. Create the file owned by `pydhcpd` and reload | Al recargar, no se puede abrir el log. El demonio sigue activo y los mensajes van al journal. Cree el archivo con dueño `pydhcpd` y recargue |
| `WARNING: pydhcp.env missing -fallback` | `pydhcp.env` does not exist. Default values are used | `pydhcp.env` no existe. Se usan los valores por defecto |
| `WARNING: <KEY> invalid -fallback`<br>`WARNING: <KEY> low -fallback` | A numeric key in `pydhcp.env` is not a number, or is below 1. Its default is used | Una clave numérica de `pydhcp.env` no es un número, o es menor que 1. Se usa su valor por defecto |
| `WARNING: cleanup-interval <N> < 5 -fallback` | `cleanup-interval` is below 5. It is raised to 5 | `cleanup-interval` es menor que 5. Se sube a 5 |
| `WARNING: cleanup-interval <N> > pool min <M> -alert` | Expired leases are swept less often than the shortest pool lease lasts | Las concesiones expiradas se barren con menos frecuencia de lo que dura la concesión más corta |
| `WARNING: range outside pool ignored -alert` | `pydhcpd.conf` has a `range` outside `pool { }`. That range is not used | `pydhcpd.conf` tiene un `range` fuera de `pool { }`. Ese rango no se usa |
| `WARNING: Interface <IFACE> not UP -alert` | The LAN interface has no link when the daemon starts. The daemon keeps waiting for clients | La interfaz LAN no tiene enlace al arrancar el demonio. El demonio sigue a la espera de clientes |
| `WARNING: Interface <IFACE> has no IPv4 -alert` | The LAN interface has no IPv4 address when the daemon starts | La interfaz LAN no tiene dirección IPv4 al arrancar el demonio |
| `WARNING: Interface <IFACE> down -alert` | The LAN interface was disabled. The daemon keeps running and serves again when it returns | La interfaz LAN se desactivó. El demonio sigue activo y vuelve a atender cuando la interfaz regresa |
| `WARNING: netmask not configured -alert` | `pydhcpd.conf` has no netmask. No reply can be built | `pydhcpd.conf` no tiene máscara. No se puede construir ninguna respuesta |
| `WARNING: Rate-limit hit: <MAC> -alert` | A client asked for new IPs too often | Un cliente pidió IP nuevas con demasiada frecuencia |
| `WARNING: Worker backlog full, <N> dropped -alert` | Too many requests at once. Logged once every 100 dropped packets | Demasiadas peticiones a la vez. Se registra una vez cada 100 paquetes descartados |
| `WARNING: Cannot save the lease cleanup -alert` | Expired leases were removed in memory but could not be saved | Las concesiones expiradas se quitaron en memoria pero no se pudieron guardar |
| `WARNING: Spoofed chaddr from <MAC> -alert` | The MAC inside the packet differs from the sender's MAC | La MAC dentro del paquete no coincide con la MAC del emisor |
| `WARNING: Spoofed relay from <IP> -alert` | A relayed packet does not come from a valid relay | Un paquete reenviado no viene de un relay válido |
| `WARNING: Reload failed, no server-id -fallback`<br>`WARNING: Reload failed -fallback` | A reload found an invalid `pydhcpd.conf`. The previous configuration stays | Una recarga encontró un `pydhcpd.conf` inválido. Se mantiene la configuración anterior |

> Discarded requests: a client request that the daemon cannot process is discarded. Only that client gets no answer; the other clients are not affected. The reason is one of `missing field`, `invalid value`, `truncated packet` or `unexpected data`. If the lines repeat, check that device.
>
> Peticiones descartadas: una petición que el demonio no puede procesar se descarta. Solo ese cliente queda sin respuesta; los demás no se ven afectados. El motivo es uno de `missing field`, `invalid value`, `truncated packet` o `unexpected data`. Si las líneas se repiten, revise ese dispositivo.

```text
2026-11-12 10:05:00 INFO: 11:22:33:44:55:66 discarded: missing field -skip
```

#### Client name limits

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Lease records store a sanitized name of at most 64 characters; ACL generation accepts at most 63.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Las concesiones guardan un nombre depurado de hasta 64 caracteres. El generador ACL admite hasta 63.
    </td>
  </tr>
</table>

### Runtime files

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Files generated at runtime (not included in the repository):
    </td>
    <td style="width: 50%; vertical-align: top;">
      Archivos creados durante la ejecución, no incluidos en el repositorio:
    </td>
  </tr>
</table>

```
/etc/pydhcp/core/pydhcpd.leases                  # Active leases database
/var/lib/pydhcp-dns/records.json                 # Managed local DNS records
/var/lib/pydhcp-dns/publish.lock                 # DNS synchronization lock
/etc/unbound/unbound.conf.d/forward.conf.pydns.bak # Previous DNS configuration when --configure changes it
/run/pydhcp/pydhcpd.pid                          # PID file, written by the daemon
                                                 # (systemd creates the directory)
/etc/bak/pydhcp/pybk_<TIMESTAMP>.zip             # Selected paths archived by tools/pybk.sh, up to 3 kept
/etc/pydhcp/core/pydhcpd.conf.webmin.bak         # Rollback copy written by the Webmin module (pywebmin.sh) on each save, 1 kept
/etc/webmin/pydhcp/.csrf_token                   # CSRF secret for the Webmin module (pywebmin.sh), mode 0600
/etc/unbound/unbound.conf.d/blockdns.conf.webmin.bak # Previous blocklist, written by the DNS lists module on each save
/etc/unbound/unbound.conf.d/allowdns.conf.webmin.bak # Previous allowlist, written by the DNS lists module on each save
/etc/webmin/pydns/.csrf_token                    # CSRF secret for the DNS lists module (pydnswebmin.sh), mode 0600
```

### DNS Unbound

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP combines its Python DHCP daemon with Unbound as a separate DNS service. DHCP announces the server LAN IP through option 6 and the local domain through option 15. Unbound answers local names and forwards external queries to its configured upstream servers. <code>core/pydns.py</code> connects both services by publishing names from static reservations and active leases.
    </td>
    <td style="width: 50%; vertical-align: top;">
      PyDHCP combina su demonio DHCP Python con Unbound como servicio DNS separado. DHCP anuncia la IP LAN del servidor mediante la opción 6. Anuncia el dominio local mediante la opción 15. Unbound responde nombres locales y reenvía consultas externas a los servidores configurados. <code>core/pydns.py</code> integra ambos servicios publicando nombres de reservas fijas y concesiones activas.
    </td>
  </tr>
</table>

#### Components

| Component | Description | Descripción |
|---|---|---|
| `pysetup.sh` | Selects LAN/IP, calculates the subnet, asks for DNS1/DNS2 and local domain, and deploys Unbound and publication units | Selecciona LAN/IP, calcula la subred, pregunta DNS1/DNS2 y dominio local, e instala Unbound y las unidades de publicación |
| `pydhcp.env` | `SERVER_IP`, `SERV_SUBNET`, `SERV_MASK` and `SERV_DOMAIN` define the local DNS environment. `SERV_DNS` contains the DNS addresses announced to clients | `SERVER_IP`, `SERV_SUBNET`, `SERV_MASK` y `SERV_DOMAIN` definen el entorno DNS local. `SERV_DNS` contiene las direcciones DNS anunciadas a los clientes |
| `core/pydhcpd.py` | Serves DHCP options 6 and 15; persists client hostnames in `core/pydhcpd.leases` | Entrega las opciones DHCP 6 y 15; guarda los nombres de clientes en `core/pydhcpd.leases` |
| `core/pydhcpd.conf` | Defines the DHCP domain, client DNS addresses and named static reservations | Define el dominio DHCP, los DNS de clientes y las reservas fijas con nombre |
| `core/pydhcpd.leases` | Supplies dynamic client names, addresses, binding states and expiry times | Proporciona nombres dinámicos, direcciones, estados y vencimientos de las concesiones |
| `conf/forward.conf` | Installer template. Installation generates `/etc/unbound/unbound.conf.d/forward.conf` directly; it defines listeners, access-control, local zone and upstream DNS servers | Plantilla del instalador. La instalación genera directamente `/etc/unbound/unbound.conf.d/forward.conf`; define escucha, access-control, zona local y servidores DNS externos |
| `conf/blockdns.conf`, `conf/allowdns.conf` | DNS blocklist and allowlist, installed in `/etc/unbound/unbound.conf.d/`. See Blocklist and allowlist | Listas negra y blanca de DNS, instaladas en `/etc/unbound/unbound.conf.d/`. Ver Blocklist and allowlist |
| `tools/pydnswebmin.sh` | Optional Webmin module that shows the activity of both lists and edits them. See pydnswebmin | Módulo opcional de Webmin que muestra la actividad de las dos listas y permite editarlas. Ver pydnswebmin |
| `tools/pybk.sh` | Backs up `/etc/unbound` and `/etc/default/unbound`. Restores `forward.conf`, both lists and `/etc/default/unbound` | Respalda `/etc/unbound` y `/etc/default/unbound`. Restaura `forward.conf`, las dos listas y `/etc/default/unbound` |
| `unbound.service` | Runs DNS independently from the DHCP daemon; serves local records and forwards external queries | Ejecuta DNS independientemente del demonio DHCP; responde registros locales y reenvía consultas externas |
| `core/pydns.py` | Essential synchronization component. Publishes A/PTR records using authenticated local `unbound-control`, preserving unrelated records | Componente esencial de sincronización. Publica registros A/PTR mediante `unbound-control` local autenticado y conserva registros ajenos |
| `core/pydns.py --configure` | Synchronizes interface, access-control and local domain, then publishes names in the same invocation and lock | Sincroniza interfaz, access-control y dominio local; después publica nombres en la misma ejecución y bloqueo |
| `tools/pyleases.sh` / UHM `core/uhmleases.sh` | Rebuild DHCP configuration, start DHCP, then invoke `pydns.py --configure` once | Reconstruyen la configuración DHCP, arrancan DHCP y ejecutan `pydns.py --configure` una vez |
| `pydhcp-dns.service` | Runs the publisher as a root oneshot service with a private state directory | Ejecuta el publicador como servicio oneshot de root con un directorio de estado privado |
| `pydhcp-dns.path` | Launches publication when leases, DHCP configuration or `pydhcp.env` change | Activa la publicación cuando cambian las concesiones, la configuración DHCP o `pydhcp.env` |
| `pydhcp-dns.timer` | Reconciles five seconds after the publication service becomes inactive; handles expirations and missing records after Unbound restarts | Reconcilia cinco segundos después de quedar inactivo el publicador; gestiona vencimientos y registros ausentes tras reiniciar Unbound |
| `/var/lib/pydhcp-dns/records.json` | Tracks managed records so obsolete names can be removed without deleting unrelated records | Registra los datos administrados para eliminar nombres obsoletos sin borrar registros ajenos |
| `/var/lib/pydhcp-dns/publish.lock` | Serializes direct reloads and automatic name publication | Evita ejecuciones simultáneas entre recargas directas y publicación automática |

#### Blocklist and allowlist

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Unbound checks two local lists before asking the upstream DNS servers. Both are installed with a commented example, so they block nothing until you add domains.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Unbound revisa dos listas locales antes de preguntar a los DNS externos. Ambas se instalan con un ejemplo comentado, así que no bloquean nada hasta que agregues dominios.
    </td>
  </tr>
</table>

| List | Description | Descripción |
|---|---|---|
| `blockdns.conf` | Blocks each domain and all its subdomains. The client receives `NXDOMAIN` | Bloquea cada dominio y todos sus subdominios. El equipo recibe `NXDOMAIN` |
| `allowdns.conf` | Exceptions: subdomains of a blocked domain that must work. Only if the exact same name is in both lists, the block wins | Excepciones: subdominios de un dominio bloqueado que deben funcionar. Solo si el mismo nombre exacto está en ambas listas, gana el bloqueo |

```text
# /etc/unbound/unbound.conf.d/blockdns.conf
server:
    log-local-actions: yes
    local-zone: "example.com" always_nxdomain

# /etc/unbound/unbound.conf.d/allowdns.conf
server:
    local-zone: "mail.example.com" always_transparent
```

| Requested domain<br>Dominio pedido | Result with this example | Resultado con este ejemplo |
|---|---|---|
| `example.com`, `www.example.com` | Blocked: `example.com` is in the blocklist | Bloqueado: `example.com` está en la lista negra |
| `mail.example.com` | Allowed: the longest matching name decides, and it is in the allowlist | Permitido: decide el nombre más largo que coincide, y está en la lista blanca |
| `example.org` | Allowed: it is in no list | Permitido: no está en ninguna lista |

```bash
# Check and apply | Comprobar y aplicar
sudo unbound-checkconf && sudo systemctl reload unbound

# View the activity of the last hour | Ver la actividad de la última hora
sudo journalctl -u unbound --since "1 hour ago" -g "always_(nxdomain|transparent)"
```

> Always run `unbound-checkconf` first: Unbound stops if it reloads a configuration with errors. The allowlist does not unblock what the upstream DNS servers block, and the lists only affect clients that use this server as DNS. `log-local-actions` also records the queries for local names.
>
> Ejecuta siempre `unbound-checkconf` primero: Unbound se detiene si recarga una configuración con errores. La lista blanca no desbloquea lo que bloquean los DNS externos, y las listas solo afectan a los equipos que usan este servidor como DNS. `log-local-actions` también registra las consultas de nombres locales.

#### Resolution flow

| Query or event | Description | Descripción |
|---|---|---|
| DHCP assignment | The client receives its address, server LAN IP as DNS, and `SERV_DOMAIN` as local domain | El cliente recibe su dirección, la IP LAN del servidor como DNS y `SERV_DOMAIN` como dominio local |
| Local forward lookup | `portatil-ana.home.arpa` resolves to its published IPv4 address through an A record | `portatil-ana.home.arpa` resuelve su dirección IPv4 publicada mediante un registro A |
| Local reverse lookup | A PTR record maps the published IPv4 address to the full local hostname | Un registro PTR relaciona la dirección IPv4 publicada con el nombre local completo |
| External lookup | Client → Unbound → configured upstream DNS. The installed configuration uses forwarding, not direct recursion from root servers | Cliente → Unbound → DNS externo configurado. La instalación utiliza reenvío, no recursión directa desde servidores raíz |
| Name changes | The publisher updates local records through `unbound-control` without restarting Unbound | El publicador actualiza los registros locales mediante `unbound-control` sin reiniciar Unbound |
| Network/domain changes | A DHCP rebuild invokes `--configure`; changed Unbound configuration is validated and replaced before restarting the DNS service | La reconstrucción DHCP ejecuta `--configure`; valida y reemplaza la configuración Unbound modificada antes de reiniciar DNS |
| DNS failure during rebuild | The reload reports ERROR; DHCP has already started and remains running | La recarga informa ERROR; DHCP ya está iniciado y continúa funcionando |

#### Operation

| Component | Description | Descripción |
|---|---|---|
| Unbound | Installed as a forwarding resolver. DHCP option 6 announces the server LAN IP | Instalado como resolutor de reenvío. La opción DHCP 6 anuncia la IP LAN del servidor |
| Conflict checks | Installation aborts for installed `bind9` or `pdns-recursor`, even when stopped. An existing PyDHCP installation aborts before checking Unbound | La instalación aborta con `bind9` o `pdns-recursor` instalados, aunque estén detenidos. Si PyDHCP ya está instalado, aborta antes de comprobar Unbound |
| Existing Unbound | Reuses the installed package after confirmation, before package installation or configuration changes. The prompt identifies `forward.conf`, `/etc/default/unbound`, local control setup and enabling/restarting Unbound. The prompt uses `[Y/n]`. Enter or Yes continues; No cancels installation. Existing versions of both configuration files are copied to adjacent `.bak` files before replacement | Reutiliza el paquete instalado después de confirmar, antes de instalar paquetes o modificar configuraciones. La pregunta identifica `forward.conf`, `/etc/default/unbound`, el control local y la habilitación/reinicio de Unbound. La confirmación usa `[Y/n]`. Enter o Sí continúa; No cancela la instalación. Copia ambos archivos existentes a archivos `.bak` junto a los originales antes de reemplazarlos |
| DNS prompts | DNS1 defaults to `1.1.1.2`; DNS2 defaults to `1.0.0.2`. The template retains `9.9.9.9` as a third upstream | DNS1 propone `1.1.1.2`; DNS2 propone `1.0.0.2`. La plantilla conserva `9.9.9.9` como tercer servidor externo |
| Configuration | `/etc/unbound/unbound.conf.d/forward.conf`: loopback/LAN listeners, LAN access, local zone and authenticated loopback control | `/etc/unbound/unbound.conf.d/forward.conf`: escucha local/LAN, acceso LAN, zona local y control autenticado por loopback |
| Domain | `SERV_DOMAIN` generates DHCP option 15. Option 119 is excluded | `SERV_DOMAIN` genera la opción DHCP 15. La opción 119 queda excluida |
| Publication | `core/pydns.py` reads current reservations and unexpired active leases; publishes A/PTR through `unbound-control` | `core/pydns.py` lee reservas actuales y concesiones activas vigentes; publica A/PTR mediante `unbound-control` |
| Names | Accepts valid single-label hostnames or the same hostname under `SERV_DOMAIN`. Invalid names are excluded. `wpad` and `isatap` are published only from reservations | Acepta nombres válidos de una etiqueta o ese nombre dentro de `SERV_DOMAIN`. Excluye nombres inválidos. `wpad` e `isatap` solo se publican desde reservas |
| Duplicates | Reservations win; dynamic ties prefer latest expiry, then name/IP. Reserved MACs/IPs cannot publish dynamic alternatives | Prioriza reservas; entre concesiones, prioriza vencimiento posterior y después nombre/IP. Las MAC/IP reservadas no publican alternativas dinámicas |
| Triggers | File changes and DHCP rebuilds trigger publication. A five-second timer removes expired records and restores records after Unbound restarts | Los cambios de archivos y reconstrucciones DHCP activan la publicación. Un temporizador de cinco segundos elimina registros vencidos y repone registros después de reiniciar Unbound |
| TTL | Local records use at most 30 seconds, bounded by dynamic lease expiry | Los registros locales utilizan hasta 30 segundos, limitados por el vencimiento de las concesiones dinámicas |
| Ownership | `/var/lib/pydhcp-dns` is root-only (`0700`). Publication preserves unrelated records and refuses conflicting records managed elsewhere | `/var/lib/pydhcp-dns` pertenece exclusivamente a root (`0700`). La publicación conserva registros ajenos y rechaza registros en conflicto administrados externamente |
| Updates | Code updates preserve DNS configuration. They create the DNS lists only if they are missing. Installations without DNS integration require reinstalling | Las actualizaciones conservan la configuración DNS. Crean las listas DNS solo si faltan. Las instalaciones sin integración DNS requieren reinstalación |
| Removal | Removes publication units/state. If PyDHCP installed Unbound, removes `forward.conf` and stops and disables Unbound. Both DNS lists are always removed. A reused Unbound gets back its previous files and its enabled/active state; files it did not have before are removed. If you choose to remove Unbound, its package and configuration are removed instead. Other packages remain installed | Elimina unidades/estado de publicación. Si PyDHCP instaló Unbound, elimina `forward.conf` y detiene y deshabilita Unbound. Las dos listas DNS se eliminan siempre. Un Unbound reutilizado recupera sus archivos anteriores y su estado habilitado/activo; los archivos que no tenía se eliminan. Si eliges eliminar Unbound, se eliminan su paquete y su configuración. Los demás paquetes se conservan |
| Configuration reloads | `pyleases.sh` and `uhmleases.sh` invoke `core/pydns.py --configure`. It synchronizes LAN interface, access-control and local zone from `pydhcp.env`, validates before replacing, and restarts Unbound only when configuration changes. Failed restarts restore the previous file | `pyleases.sh` y `uhmleases.sh` ejecutan `core/pydns.py --configure`. Sincroniza interfaz LAN, access-control y zona local desde `pydhcp.env`, valida antes de reemplazar y reinicia Unbound solamente si cambia la configuración. Restaura el archivo anterior si falla el reinicio |
| Short names | Client suffix handling determines whether `portatil-ana` expands to the full name; verify Windows and systemd-resolved clients | El cliente determina si completa `portatil-ana` con el dominio; verifique clientes Windows y systemd-resolved |

## ACKNOWLEDGMENTS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      Thanks are due to the Internet Systems Consortium (ISC) and NLnet Labs, and especially to the developers who created ISC-DHCP and Unbound. Without their work, PyDHCP would not have been possible.
    </td>
    <td style="width: 50%; vertical-align: top;">
      Se agradece a Internet Systems Consortium (ISC) y a NLnet Labs, y especialmente a los desarrolladores que crearon ISC-DHCP y Unbound. Sin esta base, PyDHCP no habría sido posible.
    </td>
  </tr>
</table>

| Project | Version | Status |
| :-----: | :-----: | :----: |
| [ISC-DHCP](https://github.com/isc-projects/dhcp) | 4.4.3-P1-4ubuntu2 | EOL/EOS 2022 |
| [Unbound](https://nlnetlabs.nl/projects/unbound/about/) | Distribution package | Active |

## NOTICE

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <strong>This repository</strong>
      <ul>
        <li>May include third-party components.</li>
        <li>Does not accept Pull Requests. Changes must be proposed via Issues.</li>
        <li>This project does not support backward compatibility. New versions may require configuration changes or reinstallation.</li>
        <li>Adding custom tasks to the project's cron file is not recommended because each installation or update rewrites it.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <strong>Este repositorio</strong>
      <ul>
        <li>Puede incluir componentes de terceros.</li>
        <li>No acepta Pull Requests. Los cambios deben proponerse mediante Issues.</li>
        <li>Este proyecto no soporta retrocompatibilidad. Las nuevas versiones pueden requerir cambios de configuración o una reinstalación.</li>
        <li>No se recomienda programar tareas propias en el cron del proyecto, ya que se reescribe en cada instalación o actualización.</li>
      </ul>
    </td>
  </tr>
</table>

## LIMITATIONS

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>Follows a non-standard workflow. Published commits may be rewritten or removed without notice as part of the debugging and improvement process.</li>
      </ul>
    </td>
    <td style="width: 50%; vertical-align: top;">
      <ul>
        <li>Utiliza un flujo de trabajo no convencional. Los commits publicados pueden ser reescritos o eliminados sin previo aviso como parte del proceso de depuración y mejora.</li>
      </ul>
    </td>
  </tr>
</table>

## SPONSOR THIS PROJECT

---

[![Image](https://raw.githubusercontent.com/maravento/winexternal/master/img/maravento-paypal.png)](https://paypal.me/maravento)

## PROJECT LICENSES

---

<table width="100%">
  <tr>
    <td style="width: 50%; vertical-align: top;">
      This project uses a dual-licensing model to balance software freedom with content protection:
    </td>
    <td style="width: 50%; vertical-align: top;">
      Este proyecto utiliza un modelo de licencia dual para equilibrar la libertad del software con la protección del contenido:
    </td>
  </tr>
</table>

| Content | Licensed Under |
|---|---|
|Scripts, Binaries, Infrastructure|[![GPL-3.0](https://img.shields.io/badge/Open_Core-GPLv3-blue.svg?style=for-the-badge&labelWidth=120&logoWidth=20)](LICENSE)|
|RAG, Workers, Specialized Modules, Docs|[![CC](https://img.shields.io/badge/Core_Engine-CC_BY--NC--ND_4.0-lightgrey.svg?style=for-the-badge&labelWidth=120&logoWidth=20)](docs/LICENSE-CC-BY-NC-ND-4.0.md)|

## DISCLAIMER

---

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
