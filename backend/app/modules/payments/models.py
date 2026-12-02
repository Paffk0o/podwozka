import uuid
from datetime import datetime

from sqlalchemy import DateTime, ForeignKey, Integer, String, Uuid, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.db import Base, TimestampMixin


class Payment(TimestampMixin, Base):
    """One Stripe PaymentIntent per online-paid ride.

    The payment state the apps see is `rides.payment_status`, changed only by webhooks.
    `action` remembers what the backend last asked Stripe to do (capture / cancel / refund);
    the sweeper retries it if no webhook confirmed the result.
    """

    __tablename__ = "payments"

    id: Mapped[uuid.UUID] = mapped_column(Uuid, primary_key=True, default=uuid.uuid4)
    ride_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("rides.id", ondelete="CASCADE"), unique=True, nullable=False
    )
    provider: Mapped[str] = mapped_column(String(16), nullable=False, default="stripe")
    provider_intent_id: Mapped[str] = mapped_column(String(255), unique=True, nullable=False)
    method: Mapped[str] = mapped_column(String(16), nullable=False)
    amount: Mapped[int] = mapped_column(Integer, nullable=False)
    currency: Mapped[str] = mapped_column(String(3), nullable=False)
    action: Mapped[str | None] = mapped_column(String(16))
    action_attempts: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    action_requested_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class StripeEvent(Base):
    """Processed webhook events (idempotency: a repeated `event.id` is a no-op)."""

    __tablename__ = "stripe_events"

    id: Mapped[str] = mapped_column(String(255), primary_key=True)
    type: Mapped[str] = mapped_column(String(100), nullable=False)
    received_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False
    )
