"""
Password reset: the flow, and the ways it must refuse.

Before this existed, forgetting a password meant losing the account for good
-- there was no email in the system at all, so there was no route back in.

The happy path here is the least interesting part. A six-digit code is only a
million combinations, and the endpoint that starts the flow is reachable by
anyone with an email address, so most of these assert what the flow *won't*
do: confirm whether an address has an account, accept a stale or
already-spent code, allow unlimited guesses, or leave a thief's month-long
session alive after the owner locks the door.
"""
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi import HTTPException

from app.api.routes import auth as auth_routes
from app.api.routes.auth import (
    RESET_CODE_MINUTOS,
    RESET_MAX_INTENTOS,
    ForgotPasswordRequest,
    ResetPasswordRequest,
    forgot_password,
    reset_password,
)
from app.core.security import get_password_hash, verify_password
from app.models.cliente import AuthProvider, Cliente


@pytest.fixture(autouse=True)
def _capture_email(monkeypatch):
    """Nothing in these tests may reach a real provider."""
    enviados: list[dict] = []

    async def _send_reset_code(*, to, code, minutes, language="en"):
        enviados.append({"to": to, "code": code, "minutes": minutes, "language": language})
        return True

    async def _send_welcome(**kw):
        return True

    monkeypatch.setattr(auth_routes.email_service, "send_reset_code", _send_reset_code)
    monkeypatch.setattr(auth_routes.email_service, "send_welcome", _send_welcome)
    return enviados


async def _customer(db, *, provider=AuthProvider.email, password="original-password"):
    c = Cliente(
        email=f"{uuid.uuid4()}@example.com",
        auth_provider=provider,
        hashed_password=get_password_hash(password) if provider == AuthProvider.email else None,
        nombre="Reset Test",
        idioma="en",
    )
    db.add(c)
    await db.commit()
    await db.refresh(c)
    return c


async def _request_code(db, email, enviados) -> str:
    await forgot_password(ForgotPasswordRequest(email=email), db)
    return enviados[-1]["code"]


# --------------------------------------------------------------------------
# The flow
# --------------------------------------------------------------------------

@pytest.mark.asyncio
async def test_a_customer_can_set_a_new_password_and_sign_in_with_it(full_db_session, _capture_email):
    cliente = await _customer(full_db_session, password="the-old-one")
    code = await _request_code(full_db_session, cliente.email, _capture_email)

    assert _capture_email[-1]["to"] == cliente.email
    assert _capture_email[-1]["minutes"] == RESET_CODE_MINUTOS
    assert len(code) == 6 and code.isdigit()

    await reset_password(
        ResetPasswordRequest(email=cliente.email, code=code, new_password="a-brand-new-one"),
        full_db_session,
    )
    await full_db_session.refresh(cliente)

    assert verify_password("a-brand-new-one", cliente.hashed_password)
    assert not verify_password("the-old-one", cliente.hashed_password)


@pytest.mark.asyncio
async def test_the_code_is_never_stored_in_the_clear(full_db_session, _capture_email):
    """A database leak must not hand over live reset codes."""
    cliente = await _customer(full_db_session)
    code = await _request_code(full_db_session, cliente.email, _capture_email)
    await full_db_session.refresh(cliente)

    assert cliente.reset_code_hash is not None
    assert code not in cliente.reset_code_hash
    assert verify_password(code, cliente.reset_code_hash)


@pytest.mark.asyncio
async def test_resetting_signs_out_every_existing_session(full_db_session, _capture_email):
    """
    The reason this matters: someone resetting may be doing it *because*
    another party has their old password, and tokens here last 30 days. A
    stale session surviving the reset would outlive the lock change by a
    month.
    """
    cliente = await _customer(full_db_session)
    version_antes = cliente.token_version
    code = await _request_code(full_db_session, cliente.email, _capture_email)

    await reset_password(
        ResetPasswordRequest(email=cliente.email, code=code, new_password="a-brand-new-one"),
        full_db_session,
    )
    await full_db_session.refresh(cliente)

    assert cliente.token_version == version_antes + 1


@pytest.mark.asyncio
async def test_resetting_also_clears_a_login_lockout(full_db_session, _capture_email):
    """Someone locked out from guessing their own forgotten password should
    not stay locked out after proving they own the mailbox."""
    cliente = await _customer(full_db_session)
    cliente.intentos_fallidos = auth_routes.MAX_INTENTOS
    cliente.bloqueado_hasta = datetime.now(timezone.utc) + timedelta(minutes=5)
    await full_db_session.commit()

    code = await _request_code(full_db_session, cliente.email, _capture_email)
    await reset_password(
        ResetPasswordRequest(email=cliente.email, code=code, new_password="a-brand-new-one"),
        full_db_session,
    )
    await full_db_session.refresh(cliente)

    assert cliente.intentos_fallidos == 0
    assert cliente.bloqueado_hasta is None


# --------------------------------------------------------------------------
# What it refuses
# --------------------------------------------------------------------------

@pytest.mark.asyncio
async def test_it_will_not_say_whether_an_address_has_an_account(full_db_session, _capture_email):
    """
    Identical answer for a real account, an unknown address, and a
    Google/Apple account with no password -- otherwise this endpoint is a way
    to ask "does this person use Lucaku?".
    """
    real = await _customer(full_db_session)
    social = await _customer(full_db_session, provider=AuthProvider.google)

    r1 = await forgot_password(ForgotPasswordRequest(email=real.email), full_db_session)
    r2 = await forgot_password(ForgotPasswordRequest(email="nobody@example.com"), full_db_session)
    r3 = await forgot_password(ForgotPasswordRequest(email=social.email), full_db_session)

    assert r1.message == r2.message == r3.message
    # ...and only the real one actually got an email.
    assert [e["to"] for e in _capture_email] == [real.email]


@pytest.mark.asyncio
async def test_a_wrong_code_is_rejected(full_db_session, _capture_email):
    cliente = await _customer(full_db_session, password="the-old-one")
    code = await _request_code(full_db_session, cliente.email, _capture_email)
    wrong = "000000" if code != "000000" else "111111"

    with pytest.raises(HTTPException) as exc:
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code=wrong, new_password="a-brand-new-one"),
            full_db_session,
        )
    assert exc.value.status_code == 400

    await full_db_session.refresh(cliente)
    assert verify_password("the-old-one", cliente.hashed_password), "password changed on a bad code"


@pytest.mark.asyncio
async def test_guessing_is_capped(full_db_session, _capture_email):
    """
    Six digits is a million combinations, so expiry alone is not a defence.
    After the cap the code is burned -- even the correct one stops working,
    which is the point: an attacker burning through guesses must not be able
    to keep going, and the owner can always request a fresh code.
    """
    cliente = await _customer(full_db_session, password="the-old-one")
    code = await _request_code(full_db_session, cliente.email, _capture_email)
    wrong = "000000" if code != "000000" else "111111"

    for _ in range(RESET_MAX_INTENTOS):
        with pytest.raises(HTTPException):
            await reset_password(
                ResetPasswordRequest(email=cliente.email, code=wrong, new_password="a-brand-new-one"),
                full_db_session,
            )

    with pytest.raises(HTTPException):
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code=code, new_password="a-brand-new-one"),
            full_db_session,
        )

    await full_db_session.refresh(cliente)
    assert verify_password("the-old-one", cliente.hashed_password)
    assert cliente.reset_code_hash is None, "a burned code must not stay on the account"


@pytest.mark.asyncio
async def test_an_expired_code_is_rejected_and_discarded(full_db_session, _capture_email):
    cliente = await _customer(full_db_session, password="the-old-one")
    code = await _request_code(full_db_session, cliente.email, _capture_email)

    await full_db_session.refresh(cliente)
    cliente.reset_code_expira = datetime.now(timezone.utc) - timedelta(seconds=1)
    await full_db_session.commit()

    with pytest.raises(HTTPException):
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code=code, new_password="a-brand-new-one"),
            full_db_session,
        )

    await full_db_session.refresh(cliente)
    assert verify_password("the-old-one", cliente.hashed_password)
    assert cliente.reset_code_hash is None


@pytest.mark.asyncio
async def test_a_code_cannot_be_used_twice(full_db_session, _capture_email):
    cliente = await _customer(full_db_session)
    code = await _request_code(full_db_session, cliente.email, _capture_email)

    await reset_password(
        ResetPasswordRequest(email=cliente.email, code=code, new_password="first-new-password"),
        full_db_session,
    )
    with pytest.raises(HTTPException):
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code=code, new_password="second-new-password"),
            full_db_session,
        )

    await full_db_session.refresh(cliente)
    assert verify_password("first-new-password", cliente.hashed_password)


@pytest.mark.asyncio
async def test_requesting_again_invalidates_the_previous_code(full_db_session, _capture_email):
    """Two live codes would double an attacker's surface for no benefit."""
    cliente = await _customer(full_db_session)
    primero = await _request_code(full_db_session, cliente.email, _capture_email)
    segundo = await _request_code(full_db_session, cliente.email, _capture_email)
    assert primero != segundo

    with pytest.raises(HTTPException):
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code=primero, new_password="a-brand-new-one"),
            full_db_session,
        )

    await reset_password(
        ResetPasswordRequest(email=cliente.email, code=segundo, new_password="a-brand-new-one"),
        full_db_session,
    )
    await full_db_session.refresh(cliente)
    assert verify_password("a-brand-new-one", cliente.hashed_password)


@pytest.mark.asyncio
async def test_a_social_account_cannot_be_turned_into_a_password_account(full_db_session, _capture_email):
    """Reset must never be a way to attach a password to a Google/Apple
    account and bypass the provider entirely."""
    cliente = await _customer(full_db_session, provider=AuthProvider.google)

    with pytest.raises(HTTPException):
        await reset_password(
            ResetPasswordRequest(email=cliente.email, code="123456", new_password="a-brand-new-one"),
            full_db_session,
        )

    await full_db_session.refresh(cliente)
    assert cliente.hashed_password is None
