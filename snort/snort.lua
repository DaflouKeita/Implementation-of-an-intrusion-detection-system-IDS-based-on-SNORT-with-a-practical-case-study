---------------------------------------------------------------------------
-- snort.lua  –  Snort 3 main configuration file
-- Project   : IDS based on Snort 3 with practical case study
-- Environment: Three-VM VMware lab (Kali / DVWA / IDS)
-- Reference : https://snort.org/documents
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- Section 1 – Network variables
-- Adapt these IP ranges to match your VMware lab subnet.
---------------------------------------------------------------------------

-- The protected network (HOME_NET).
-- install_snort.sh replaces this value with your actual CIDR argument.
HOME_NET = '192.168.1.0/24'

-- The attacker VM (Kali Linux).
ATTACKER_NET = '192.168.1.100/32'

-- Everything outside the home network is considered external.
EXTERNAL_NET = '!' .. HOME_NET

-- Servers running inside the lab.
HTTP_SERVERS = HOME_NET
DNS_SERVERS  = HOME_NET
SMTP_SERVERS = HOME_NET
SQL_SERVERS  = HOME_NET
FTP_SERVERS  = HOME_NET
SIP_SERVERS  = HOME_NET
SSH_SERVERS  = HOME_NET
TELNET_SERVERS = HOME_NET

---------------------------------------------------------------------------
-- Section 2 – Port variables
---------------------------------------------------------------------------

HTTP_PORTS = '{ 80 81 443 591 593 8000 8008 8080 8088 8090 8443 8888 9000 9443 }'
SHELLCODE_PORTS = '!80'
ORACLE_PORTS = '1024:'
SSH_PORTS    = '22'
FTP_PORTS    = '{ 21 2100 3535 }'
SIP_PORTS    = '{ 5060 5061 5600 }'
FILE_DATA_PORTS = HTTP_PORTS

---------------------------------------------------------------------------
-- Section 3 – Detection engine
---------------------------------------------------------------------------

search_engine =
{
    -- Split-search multi-pattern algorithm (fast and accurate).
    search_method = 'hyperscan',   -- use 'ac_bnfa' if hyperscan unavailable
    max_pattern_len = 20,
    detect_raw_tcp  = true,
    queue_limit = 8,
}

---------------------------------------------------------------------------
-- Section 4 – Network layer
---------------------------------------------------------------------------

network =
{
    checksum_eval = 'none',
}

---------------------------------------------------------------------------
-- Section 5 – Transport / session tracking
---------------------------------------------------------------------------

-- Global stream reassembly (required by most detection rules).
stream =
{
    max_flows = 262144,
}

stream_ip =
{
    policy = 'windows',
    max_frags = 65536,
    frag_timeout = 180,
}

stream_tcp =
{
    policy = 'windows',
    session_timeout = 180,
    detect_anomalies = true,
    require_3whs = 180,
    overlap_limit = 10,
    small_segments = { count = 3, maximum_size = 150 },
}

stream_udp =
{
    session_timeout = 180,
}

stream_icmp = { }

---------------------------------------------------------------------------
-- Section 6 – Application layer preprocessors
---------------------------------------------------------------------------

-- HTTP normalisation and inspection (required for web-attack rules).
http_inspect =
{
    request_depth  = -1,   -- full request inspection
    response_depth = -1,
    normalize_utf  = true,
    decompress_pdf = true,
    decompress_swf = true,
    normalize_javascript = true,
}

-- SSH protocol analysis (detects brute-force and protocol anomalies).
ssh =
{
    server_ports = SSH_PORTS,
    max_client_bytes    = 19600,
    max_encrypted_pkts  = 20,
    enable_respoverflow = true,
    enable_ssh1crc32    = true,
    enable_srvoverflow  = true,
    enable_protomismatch = true,
}

-- FTP/Telnet.
ftp_server =
{
    ports = FTP_PORTS,
    check_encrypted = true,
}

ftp_client = { }

telnet =
{
    ports         = '23',
    check_encrypted = true,
}

-- DNS.
dns =
{
    ports = '53',
    enable_rdata_overflow = true,
}

-- SMTP.
smtp =
{
    ports           = '{ 25 465 587 }',
    inspection_type = 'stateful',
    log_mailfrom    = true,
    log_rcptto      = true,
    log_filename    = true,
    log_email_hdrs  = true,
}

-- SSL/TLS.
ssl =
{
    ports = '{ 443 465 563 636 989 992 993 994 995 8443 }',
    trustservers   = true,
    noinspect_encrypted = true,
}

---------------------------------------------------------------------------
-- Section 7 – Port-scan detection
---------------------------------------------------------------------------

port_scan =
{
    protos    = 'all',
    scan_types = 'all',
    sense_level = 'high',
    memcap    = 10000000,
    logfile   = '/var/log/snort/portscan.log',
}

---------------------------------------------------------------------------
-- Section 8 – IPS rules
---------------------------------------------------------------------------

ips =
{
    -- 'tap' = IDS passive mode (alert only).
    -- Change to 'inline' to enable IPS drop mode (see Chapter 6 of report).
    mode = daq.mode or 'tap',

    -- Include default Snort 3 variable definitions.
    variables = default_variables,

    -- Custom detection rules.
    include = '/etc/snort/rules/local.rules',

    -- Uncomment to also load community rules (download from snort.org):
    -- include = '/etc/snort/rules/community.rules',
}

---------------------------------------------------------------------------
-- Section 9 – Alert and logging outputs
---------------------------------------------------------------------------

-- Fast text alert log  (/var/log/snort/alert_fast.txt).
alert_fast =
{
    file    = true,
    packet  = false,
    limit   = 128,
}

-- Full packet log in pcap format.
log_pcap =
{
    filename = 'snort.pcap',
    limit    = 256,
}

-- Unified2 binary output (Barnyard2 / Wazuh reader).
unified2 =
{
    filename          = 'snort.u2',
    limit             = 128,
    nostamp           = true,
    mpls_event_types  = true,
    vlan_event_types  = true,
}

---------------------------------------------------------------------------
-- Section 10 – Event filtering / suppression
--
-- Use 'event_filter' to suppress repeat alerts from known-safe hosts.
-- Use 'rate_filter' to throttle high-frequency events.
---------------------------------------------------------------------------

-- Example: suppress portscan alerts from the IDS VM's own management IP.
-- event_filter =
-- {
--     { gid = 1, sid = 1000001, type = 'limit',
--       track = 'by_src', count = 1, seconds = 60,
--       ip = '192.168.1.20' },
-- }

-- Throttle SSH brute-force alert to max 1 per 60 s per source.
-- rate_filter =
-- {
--     { gid = 1, sid = 1000010, new_action = 'alert', timeout = 60,
--       track = 'by_src', count = 5, seconds = 60 },
-- }
