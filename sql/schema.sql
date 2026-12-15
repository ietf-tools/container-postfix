BEGIN;

CREATE TABLE IF NOT EXISTS domain (
    mail_host character varying(255),
    created timestamp with time zone DEFAULT now(),
    updated timestamp with time zone DEFAULT now()
);

CREATE TABLE IF NOT EXISTS virtual (
    email character varying(255) NOT NULL,
    destination text NOT NULL,
    transport character varying(255) DEFAULT 'relay:'::character varying,
    created timestamp with time zone DEFAULT now(),
    updated timestamp with time zone DEFAULT now(),
    source character varying(50) DEFAULT 'system'::character varying,
    CONSTRAINT virtual_pkey PRIMARY KEY (email)
);

CREATE TABLE IF NOT EXISTS ombudsteam (
    email character varying(255) NOT NULL,
    allowed character varying(255) NOT NULL,
    created timestamp with time zone DEFAULT now(),
    updated timestamp with time zone DEFAULT now(),
    source character varying(50) DEFAULT 'system'::character varying
);

CREATE TABLE IF NOT EXISTS restricted_senders (
    email character varying(255) NOT NULL,
    restriction_class character varying(255) NOT NULL,
    created timestamp with time zone DEFAULT now(),
    updated timestamp with time zone DEFAULT now(),
    source character varying(50) DEFAULT 'system'::character varying
);

CREATE TABLE IF NOT EXISTS spammers (
    email character varying(255) NOT NULL,
    allowed character varying(255) NOT NULL,
    created timestamp with time zone DEFAULT now(),
    updated timestamp with time zone DEFAULT now(),
    source character varying(50) DEFAULT 'system'::character varying
);

CREATE TABLE IF NOT EXISTS smtp_users (
    id serial,
    username character varying(256),
    password character varying(256),
    CONSTRAINT smtp_users_pkey PRIMARY KEY (id)
);

-- Client blocks: networks refused at RCPT by check_client_access
-- (pgsql-client-blocks.cf). The most specific active row wins; any row in
-- client_block_exempt that contains the client overrides them all.
CREATE TABLE IF NOT EXISTS client_blocks (
    id bigserial,
    network cidr NOT NULL,
    action text NOT NULL DEFAULT '550 Blocked for spam. http://www.ietf.org/contact/',
    reason text NOT NULL,
    source character varying(50) NOT NULL,
    evidence jsonb,
    created timestamp with time zone NOT NULL DEFAULT now(),
    updated timestamp with time zone NOT NULL DEFAULT now(),
    expires timestamp with time zone,
    times_blocked integer NOT NULL DEFAULT 1,
    CONSTRAINT client_blocks_pkey PRIMARY KEY (id),
    CONSTRAINT client_blocks_network_key UNIQUE (network),
    -- a Postfix access result: 4NN/5NN text, or DUNNO to carve a host out of a blocked range
    CONSTRAINT client_blocks_action_ok CHECK (action ~ '^([45][0-9][0-9] .+|DUNNO)$'),
    -- never wider than /16 (IPv4) or /32 (IPv6)
    CONSTRAINT client_blocks_not_too_wide CHECK (
        masklen(network) >= CASE WHEN family(network) = 4 THEN 16 ELSE 32 END),
    -- automatic (jail:*) blocks always expire
    CONSTRAINT client_blocks_jail_expires CHECK (source NOT LIKE 'jail:%' OR expires IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS client_blocks_network_gist ON client_blocks USING gist (network inet_ops);

CREATE TABLE IF NOT EXISTS client_block_exempt (
    network cidr NOT NULL,
    reason text NOT NULL,
    source character varying(50) NOT NULL,
    created timestamp with time zone NOT NULL DEFAULT now(),
    updated timestamp with time zone NOT NULL DEFAULT now(),
    CONSTRAINT client_block_exempt_pkey PRIMARY KEY (network)
);
CREATE INDEX IF NOT EXISTS client_block_exempt_network_gist ON client_block_exempt USING gist (network inet_ops);

-- One row: the jail's mode (off, dry-run, enforce) and its last run.
CREATE TABLE IF NOT EXISTS client_jail_state (
    id integer NOT NULL DEFAULT 1,
    mode text NOT NULL DEFAULT 'dry-run',
    mode_changed timestamp with time zone NOT NULL DEFAULT now(),
    mode_changed_by text NOT NULL DEFAULT 'schema',
    last_run_started timestamp with time zone,
    last_run_finished timestamp with time zone,
    last_run_ok timestamp with time zone,
    last_error text,
    last_added integer NOT NULL DEFAULT 0,
    last_would_add integer NOT NULL DEFAULT 0,
    CONSTRAINT client_jail_state_pkey PRIMARY KEY (id),
    CONSTRAINT client_jail_state_one_row CHECK (id = 1),
    CONSTRAINT client_jail_state_mode_ok CHECK (mode IN ('off', 'dry-run', 'enforce'))
);
INSERT INTO client_jail_state (id) VALUES (1) ON CONFLICT DO NOTHING;

-- Postfix's client lookups also use the hostname and partial addresses
-- ("1.2.3") as keys. A plain '%s'::inet raises an error on those, and a
-- lookup error makes smtpd answer 4xx. This returns NULL instead.
CREATE OR REPLACE FUNCTION client_block_key(k text) RETURNS inet
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
BEGIN
    IF k ~ '^[0-9]{1,3}(\.[0-9]{1,3}){3}$' OR (position(':' in k) > 0 AND k ~ '^[0-9A-Fa-f:.]+$') THEN
        RETURN k::inet;
    END IF;
    RETURN NULL;
EXCEPTION WHEN others THEN
    RETURN NULL;
END $$;

COMMIT;
