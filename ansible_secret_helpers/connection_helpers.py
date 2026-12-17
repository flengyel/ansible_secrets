# /usr/local/lib/ansible_secret_helpers/connection_helpers.py
import ssl
import sqlalchemy
from sqlalchemy.engine import URL
import ldap3
from ldap3 import Server, Connection, ALL, Tls  # Requires ldap3 library

try:
    from . import secret_retriever
except ImportError:
    import secret_retriever


def _build_tls(validate_cert=True, ca_certs_file=None):
    """Build an ldap3 Tls object with certificate validation enabled by default."""
    validate = ssl.CERT_REQUIRED if validate_cert else ssl.CERT_NONE
    return Tls(validate=validate, ca_certs_file=ca_certs_file)


def create_ldap_connection(
    ldap_server,
    user_secret,
    pswd_secret,
    ca_certs_file=None,
    validate_cert=True,
):
    """Retrieve credentials and establish a secure LDAPS connection.

    Returns a bound ldap3 Connection object. Raises on failure.
    """
    oud_user = None
    oud_pswd = None
    oud = None
    try:
        oud_user = secret_retriever.get_secret(user_secret)
        oud_pswd = secret_retriever.get_secret(pswd_secret)

        tls = _build_tls(validate_cert=validate_cert, ca_certs_file=ca_certs_file)
        srv = Server(ldap_server, port=636, get_info=ALL, use_ssl=True, tls=tls)
        oud = Connection(srv, user=oud_user, password=oud_pswd, auto_bind=True)

        if not oud.bound:
            raise ConnectionError(f"Error: cannot bind to {ldap_server}")

        return oud
    except Exception:
        if oud and oud.bound:
            oud.unbind()
        raise
    finally:
        # Drop local references to credentials (note: Python strings are immutable).
        oud_user = None
        oud_pswd = None


def create_db_connection(
    dbhost,
    dbport,
    dbsid,
    user_secret,
    pswd_secret,
    engine_only=False,
):
    """Retrieve credentials and create a SQLAlchemy Oracle engine (and optional connection).

    - If engine_only is True, returns only the SQLAlchemy engine.
    - If engine_only is False (default), returns a tuple of (engine, connection).
    Raises on failure.
    """
    db_user = None
    db_pswd = None
    engine = None
    conn = None
    try:
        db_user = secret_retriever.get_secret(user_secret)
        if not db_user:
            raise RuntimeError(f"Retrieved empty username secret for '{user_secret}'")

        db_pswd = secret_retriever.get_secret(pswd_secret)
        if not db_pswd:
            raise RuntimeError(f"Retrieved empty password for '{pswd_secret}'")

        # URL.create properly escapes special characters in credentials and
        # masks passwords in string representations/logs.
        connect_url = URL.create(
            drivername="oracle+cx_oracle",
            username=db_user,
            password=db_pswd,
            host=dbhost,
            port=int(dbport),
            query={"service_name": dbsid},
        )

        engine = sqlalchemy.create_engine(connect_url, max_identifier_length=128)

        if engine_only:
            return engine
        conn = engine.connect()
        return engine, conn
    except Exception:
        if conn:
            conn.close()
        if engine:
            engine.dispose()
        raise
    finally:
        db_user = None
        db_pswd = None


def create_ntlm_connection(
    server_address,
    user_secret,
    pswd_secret,
    use_ssl=True,
    ca_certs_file=None,
    validate_cert=True,
):
    """Retrieve credentials and establish an NTLM-authenticated LDAP connection.

    Typically used for Microsoft Active Directory. Assumes user_secret stores
    the full NTLM-formatted username (e.g., 'DOMAIN\\user'). Uses LDAPS with
    certificate verification by default.

    Returns a bound ldap3 Connection object. Raises on failure.
    """
    ntlm_user = None
    ntlm_pswd = None
    conn = None
    try:
        ntlm_user = secret_retriever.get_secret(user_secret)
        ntlm_pswd = secret_retriever.get_secret(pswd_secret)

        tls = _build_tls(validate_cert=validate_cert, ca_certs_file=ca_certs_file) if use_ssl else None
        server = ldap3.Server(server_address, get_info=ldap3.ALL, use_ssl=use_ssl, tls=tls)
        conn = ldap3.Connection(
            server,
            user=ntlm_user,
            password=ntlm_pswd,
            authentication=ldap3.NTLM,
            auto_bind=True,
        )

        if not conn.bound:
            raise ldap3.core.exceptions.LDAPBindError(
                f"NTLM bind failed for user {ntlm_user}"
            )

        return conn
    except Exception:
        if conn and conn.bound:
            conn.unbind()
        raise
    finally:
        ntlm_user = None
        ntlm_pswd = None


