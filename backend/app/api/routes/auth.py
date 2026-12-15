"""
Login PRD (Juan, Draft v2) — email+password flow.

Google and Apple are out of scope for this first cut: they require OAuth
credentials created in their respective consoles (same pattern as Gmail in
the manufacturing project). auth_provider already supports those values in
the model; each one's callback endpoint is still missing.
"""
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.security import OAuth2PasswordRequestForm
from pydantic import BaseModel, EmailStr, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import get_current_cliente
from app.core.security import create_access_token, get_password_hash, verify_password
from app.db.session import get_db
from app.models.cliente import AuthProvider, Cliente
from app.services import email as email_service
from app.services.events import emitir

router = APIRouter(prefix="/auth", tags=["Login"])

MAX_INTENTOS = 5
BLOQUEO_SEGUNDOS = 60

# Password reset. Short window and a hard cap on guesses, because six digits
# is a million combinations and expiry alone would not be a defence.
RESET_CODE_MINUTOS = 15
RESET_MAX_INTENTOS = 5


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    onboarding_complete: bool  # the client routes on this: false -> Onboarding, true -> Home


class SignupRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8)
    nombre: str = Field(min_length=1, max_length=255)
    idioma: str = Field(default="es", pattern="^(es|en)$")


class ForgotPasswordRequest(BaseModel):
    email: EmailStr


class ResetPasswordRequest(BaseModel):
    email: EmailStr
    code: str = Field(min_length=6, max_length=6, pattern=r"^\d{6}$")
    new_password: str = Field(min_length=8)


class PlainMessage(BaseModel):
    """Deliberately says nothing about whether the account exists."""
    message: str


class MeResponse(BaseModel):
    id: str
    email: str
    nombre: str
    idioma: str
    auth_provider: str
    onboarding_complete: bool


@router.post("/signup", response_model=TokenResponse, status_code=201)
async def signup(data: SignupRequest, db: AsyncSession = Depends(get_db)):
    existente = await db.execute(select(Cliente).where(Cliente.email == data.email))
    cliente_existente = existente.scalar_one_or_none()
    if cliente_existente:
        # PRD: "shows a message pointing to the right way in, instead of silently
        # creating a second account" — deliberately NOT a generic error here.
        raise HTTPException(
            status_code=400,
            detail=f"This email already has an account using the '{cliente_existente.auth_provider.value}' method. Sign in with that method instead.",
        )

    cliente = Cliente(
        email=data.email,
        auth_provider=AuthProvider.email,
        hashed_password=get_password_hash(data.password),
        nombre=data.nombre,
        idioma=data.idioma,
        onboarding_complete=False,
    )
    db.add(cliente)
    await db.flush()

    await emitir(db, "account_created", customer_id=cliente.id, source="auth", method="email")
    await db.commit()

    # Non-blocking in spirit: send() swallows its own failures, so a provider
    # outage cannot cost somebody their signup. Awaited rather than
    # backgrounded because a task spawned here would outlive the request's
    # session and has nothing to report back to.
    await email_service.send_welcome(to=cliente.email, nombre=cliente.nombre, language=cliente.idioma)

    token = create_access_token(cliente.id, cliente.token_version)
    return TokenResponse(access_token=token, onboarding_complete=cliente.onboarding_complete)


@router.post("/login", response_model=TokenResponse)
async def login(form: OAuth2PasswordRequestForm = Depends(), db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(Cliente).where(Cliente.email == form.username))
    cliente = result.scalar_one_or_none()

    # Deliberately generic error — "never reveals whether the email or the password was wrong"
    error_generico = HTTPException(status_code=401, detail="Incorrect credentials")

    if cliente is None:
        raise error_generico

    if cliente.auth_provider != AuthProvider.email:
        raise HTTPException(
            status_code=400,
            detail=f"This account signs in with '{cliente.auth_provider.value}', not email and password.",
        )

    ahora = datetime.now(timezone.utc)
    if cliente.bloqueado_hasta and cliente.bloqueado_hasta > ahora:
        segundos_restantes = int((cliente.bloqueado_hasta - ahora).total_seconds())
        raise HTTPException(
            status_code=429,
            detail=f"Too many attempts. Try again in {segundos_restantes} seconds.",
        )

    if not cliente.hashed_password or not verify_password(form.password, cliente.hashed_password):
        cliente.intentos_fallidos += 1
        if cliente.intentos_fallidos >= MAX_INTENTOS:
            cliente.bloqueado_hasta = ahora + timedelta(seconds=BLOQUEO_SEGUNDOS)
            cliente.intentos_fallidos = 0
        await emitir(db, "login_failure", customer_id=cliente.id, source="auth", method="email", reason="bad_credentials")
        await db.commit()
        raise error_generico

    cliente.intentos_fallidos = 0
    cliente.bloqueado_hasta = None
    await emitir(db, "login_success", customer_id=cliente.id, source="auth", method="email")
    await db.commit()

    token = create_access_token(cliente.id, cliente.token_version)
    return TokenResponse(access_token=token, onboarding_complete=cliente.onboarding_complete)


@router.post("/forgot-password", response_model=PlainMessage)
async def forgot_password(data: ForgotPasswordRequest, db: AsyncSession = Depends(get_db)):
    """
    Start a password reset. Emails a six-digit code.

    **Always answers the same thing**, whether or not the address has an
    account, whether or not that account uses a password, and whether or not
    the email actually sent. Anything else turns this endpoint into a way to
    ask "does this person use Lucaku?", and the answer to that is nobody's
    business. The cost is that a typo'd address looks identical to success --
    which is the right trade, and why the copy says "if".

    A code is emailed, not a link, because a link needs a web page to land on
    and there is no web frontend. Signup also deliberately leaks existence
    (it tells you which method to use instead), but that is a different trade
    made knowingly in the Login PRD; it does not license leaking it here.
    """
    respuesta = PlainMessage(
        message="If that email has an account, a code is on its way. It expires in "
                f"{RESET_CODE_MINUTOS} minutes."
    )

    result = await db.execute(select(Cliente).where(Cliente.email == data.email))
    cliente = result.scalar_one_or_none()

    # No account, or an account that signs in with Google/Apple and therefore
    # has no password to reset. Same answer either way.
    if cliente is None or cliente.auth_provider != AuthProvider.email:
        return respuesta

    codigo = f"{secrets.randbelow(1_000_000):06d}"
    cliente.reset_code_hash = get_password_hash(codigo)
    cliente.reset_code_expira = datetime.now(timezone.utc) + timedelta(minutes=RESET_CODE_MINUTOS)
    cliente.reset_intentos = 0

    await emitir(db, "password_reset_requested", customer_id=cliente.id, source="auth")
    await db.commit()

    # After the commit: the code must be valid before it can arrive, or a fast
    # reader could beat the write. A failed send is logged inside the service
    # and deliberately not surfaced -- see the docstring.
    await email_service.send_reset_code(
        to=cliente.email, code=codigo, minutes=RESET_CODE_MINUTOS, language=cliente.idioma,
    )
    return respuesta


@router.post("/reset-password", response_model=PlainMessage)
async def reset_password(data: ResetPasswordRequest, db: AsyncSession = Depends(get_db)):
    """
    Finish a password reset: verify the code, set the new password, and sign
    every existing session out.

    Bumping token_version is the part that matters beyond convenience. Someone
    resetting a password may be doing it *because* another party has their
    old one, and access tokens here last 30 days -- so leaving old sessions
    alive would mean the attacker keeps their session for a month after the
    owner has locked the door.

    Unlike forgot-password, this one does report failure: by now the caller
    has supplied a code, so telling them it is wrong or stale leaks nothing
    they could not already infer, and silence would make a mistyped digit
    indistinguishable from a broken product.
    """
    invalido = HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail="That code is not valid, or it has expired. Request a new one.",
    )

    result = await db.execute(select(Cliente).where(Cliente.email == data.email))
    cliente = result.scalar_one_or_none()
    if cliente is None or cliente.auth_provider != AuthProvider.email or not cliente.reset_code_hash:
        raise invalido

    ahora = datetime.now(timezone.utc)
    if cliente.reset_code_expira is None or cliente.reset_code_expira <= ahora:
        await _descartar_codigo(db, cliente)
        raise invalido

    if cliente.reset_intentos >= RESET_MAX_INTENTOS:
        await _descartar_codigo(db, cliente)
        raise invalido

    if not verify_password(data.code, cliente.reset_code_hash):
        # Count the miss and keep the code alive for the remaining tries; the
        # cap above is what stops this being a million-guess oracle.
        cliente.reset_intentos += 1
        await db.commit()
        raise invalido

    cliente.hashed_password = get_password_hash(data.new_password)
    cliente.token_version += 1   # signs out every existing session
    cliente.intentos_fallidos = 0  # a reset also clears a login lockout
    cliente.bloqueado_hasta = None
    cliente.reset_code_hash = None
    cliente.reset_code_expira = None
    cliente.reset_intentos = 0

    await emitir(db, "password_reset_completed", customer_id=cliente.id, source="auth")
    await db.commit()

    return PlainMessage(message="Your password has been changed. Sign in with the new one.")


async def _descartar_codigo(db: AsyncSession, cliente: Cliente) -> None:
    """Burn a spent or expired code so it cannot be retried."""
    cliente.reset_code_hash = None
    cliente.reset_code_expira = None
    cliente.reset_intentos = 0
    await db.commit()


@router.post("/logout")
async def logout(
    cliente: Cliente = Depends(get_current_cliente),
    db: AsyncSession = Depends(get_db),
):
    cliente.token_version += 1  # instantly invalidates any token issued before this
    await emitir(db, "logout", customer_id=cliente.id, source="auth")
    await db.commit()
    return {"mensaje": "Logged out"}


@router.get("/me", response_model=MeResponse)
async def me(cliente: Cliente = Depends(get_current_cliente)):
    return MeResponse(
        id=str(cliente.id),
        email=cliente.email,
        nombre=cliente.nombre,
        idioma=cliente.idioma,
        auth_provider=cliente.auth_provider.value,
        onboarding_complete=cliente.onboarding_complete,
    )
