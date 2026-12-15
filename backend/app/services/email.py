"""
Transactional email, via Resend.

The product had no email of any kind until this: no welcome message, and --
the part that actually mattered -- no password reset. Anyone who forgot
their password was locked out of their account permanently, with no route
back in. For a service people are meant to wake up to every morning, that
is not a missing nicety, it is a dead end.

Deliberately small. Two messages, one provider, no templating engine, no
queue. Resend was chosen for having an HTTP API that needs no SDK (httpx is
already a dependency) and a free tier that covers this stage comfortably.

**Unconfigured is a supported state, not an error.** With no RESEND_API_KEY
-- local development, the test suite, and production until the domain is
verified -- send() logs what it would have sent and reports failure to its
caller, rather than raising. Every caller here treats a failed send as
non-fatal, because none of them should cost somebody their signup or leave
a request hanging on a third party being up.
"""
import logging
import os

import httpx

logger = logging.getLogger(__name__)

_API = "https://api.resend.com/emails"
_TIMEOUT = 10.0


def _api_key() -> str | None:
    """Read at call time, not import time, so tests and the runtime kill
    switch can change it without reimporting the module."""
    return (os.getenv("RESEND_API_KEY") or "").strip() or None


def _from_address() -> str:
    """
    The sender. Resend will not deliver from a domain you have not verified,
    so until lucaku.com carries Resend's DNS records this must stay on
    resend.dev, which only delivers to the account owner's own address --
    enough to test the flow end to end, not enough to serve customers.
    """
    return os.getenv("EMAIL_FROM", "Lucaku <onboarding@resend.dev>").strip()


def email_enabled() -> bool:
    return _api_key() is not None


async def send(*, to: str, subject: str, html: str, text: str) -> bool:
    """
    Returns whether the message was accepted by Resend. Never raises: callers
    are signup and password-reset request, and neither should fail because an
    email provider is down.

    Both a text and an html part are required rather than optional. A reset
    code that only renders in an HTML client is a reset code some people
    cannot read.
    """
    key = _api_key()
    if key is None:
        # WARNING, not INFO, and deliberately so: this app configures no
        # logging at all, so the root logger sits at WARNING and every
        # logger.info in the codebase is discarded. An INFO line here would
        # mean the one message that says "password resets are silently not
        # working" never reaches the logs -- verified by smoke-testing this
        # exact path and finding nothing.
        logger.warning("email: RESEND_API_KEY is not set; would have sent %r to %s", subject, to)
        return False

    try:
        async with httpx.AsyncClient(timeout=_TIMEOUT) as client:
            r = await client.post(
                _API,
                headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"},
                json={"from": _from_address(), "to": [to], "subject": subject,
                      "html": html, "text": text},
            )
        if r.status_code >= 400:
            # Log the status and body but never the key. A 403 here is almost
            # always an unverified sending domain.
            logger.error("email: Resend rejected %r for %s: %s %s", subject, to, r.status_code, r.text[:300])
            return False
        return True
    except Exception:
        logger.exception("email: send failed for %r to %s", subject, to)
        return False


def _shell(cuerpo: str) -> str:
    """One inline-styled wrapper. Email clients strip <style> blocks, so
    everything that must survive has to be an inline attribute."""
    return (
        '<div style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Helvetica,Arial,sans-serif;'
        'font-size:16px;line-height:1.5;color:#111;max-width:480px;margin:0 auto;padding:24px">'
        f"{cuerpo}"
        '<p style="color:#888;font-size:13px;margin-top:32px">Lucaku Audio</p>'
        "</div>"
    )


async def send_welcome(*, to: str, nombre: str, language: str = "en") -> bool:
    es = language.startswith("es")
    if es:
        subject = "Bienvenido a Lucaku"
        saludo = f"Hola {nombre},"
        linea = ("Ya puedes decirnos qué quieres seguir. Cada mañana te preparamos un audio "
                 "con lo que pasó en tus temas: solo tuyo, nunca el mismo que el de otra persona.")
    else:
        subject = "Welcome to Lucaku"
        saludo = f"Hi {nombre},"
        linea = ("Tell us what you want to follow and every morning we'll have an audio "
                 "briefing waiting on what actually happened in your topics — yours alone, "
                 "never the same one somebody else gets.")

    html = _shell(f'<p>{saludo}</p><p>{linea}</p>')
    text = f"{saludo}\n\n{linea}\n\nLucaku Audio"
    return await send(to=to, subject=subject, html=html, text=text)


async def send_reset_code(*, to: str, code: str, minutes: int, language: str = "en") -> bool:
    es = language.startswith("es")
    if es:
        subject = f"{code} es tu código de Lucaku"
        intro = "Escribe este código en la app para cambiar tu contraseña:"
        caduca = f"Caduca en {minutes} minutos."
        ignorar = "Si no fuiste tú, ignora este correo: tu contraseña no ha cambiado."
    else:
        subject = f"{code} is your Lucaku code"
        intro = "Enter this code in the app to change your password:"
        caduca = f"It expires in {minutes} minutes."
        ignorar = "If this wasn't you, ignore this email — your password has not changed."

    html = _shell(
        f"<p>{intro}</p>"
        f'<p style="font-size:32px;font-weight:600;letter-spacing:6px;margin:24px 0">{code}</p>'
        f'<p style="color:#555">{caduca}</p>'
        f'<p style="color:#555">{ignorar}</p>'
    )
    text = f"{intro}\n\n{code}\n\n{caduca}\n{ignorar}\n\nLucaku Audio"
    return await send(to=to, subject=subject, html=html, text=text)
