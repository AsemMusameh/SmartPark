"""
SmartPark v2 — Gate control service.

Decides whether to open or deny the gate based on:
  Entry: plate must have an Active reservation AND no outstanding unpaid payment.
  Exit:  plate must have an Active or Completed reservation (already paid or
         cash-on-exit allowed). Gate always opens on exit to avoid blocking.

Writes a gate_log row for every decision (audit trail).

SRP: Supabase lookup + business rule. No Flask request/response logic here.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass

from flask import current_app
from supabase import create_client, Client

logger = logging.getLogger(__name__)


@dataclass
class GateDecision:
    action: str           # "Opened" | "Denied"
    reason: str
    plate_number: str
    vehicle_id: str | None = None
    user_name: str | None = None


def check_gate(plate_number: str, gate_type: str) -> GateDecision:
    """
    Evaluate whether the gate should open for the given plate.

    Args:
        plate_number: Normalised plate string (uppercase, trimmed).
        gate_type:    "Entry" or "Exit".

    Returns:
        GateDecision with action and reason.
    """
    supabase = _get_supabase_client()

    # 1. Look up the vehicle by plate number
    vehicle_resp = (
        supabase.table("vehicles")
        .select("id, user_id, plate_number, profiles(name, user_type)")
        .eq("plate_number", plate_number)
        .limit(1)
        .execute()
    )

    if not vehicle_resp.data:
        decision = GateDecision(
            action="Denied",
            reason="Plate not registered in the system",
            plate_number=plate_number,
        )
        _write_gate_log(supabase, decision, gate_type)
        return decision

    vehicle = vehicle_resp.data[0]
    vehicle_id: str = vehicle["id"]
    user_name: str = vehicle.get("profiles", {}).get("name", "Unknown")
    user_type: str = vehicle.get("profiles", {}).get("user_type", "Normal")

    # 2. Look up active reservation
    res_resp = (
        supabase.table("reservations")
        .select("id, status, slot_id")
        .eq("vehicle_id", vehicle_id)
        .in_("status", ["Active", "Completed"])
        .order("created_at", desc=True)
        .limit(1)
        .execute()
    )

    if not res_resp.data:
        decision = GateDecision(
            action="Denied",
            reason="No active reservation found for this plate",
            plate_number=plate_number,
            vehicle_id=vehicle_id,
            user_name=user_name,
        )
        _write_gate_log(supabase, decision, gate_type)
        return decision

    reservation = res_resp.data[0]

    # 3. For Entry gates: check there is no unpaid/failed payment blocking access
    if gate_type == "Entry":
        payment_resp = (
            supabase.table("payments")
            .select("id, status")
            .eq("reservation_id", reservation["id"])
            .eq("status", "Pending")
            .limit(1)
            .execute()
        )
        if payment_resp.data:
            decision = GateDecision(
                action="Denied",
                reason="Outstanding unpaid balance — please settle payment first",
                plate_number=plate_number,
                vehicle_id=vehicle_id,
                user_name=user_name,
            )
            _write_gate_log(supabase, decision, gate_type)
            return decision

    # 4. VIP users get a note in the reason (for display in the gate UI)
    vip_note = " (VIP)" if user_type == "VIP" else ""
    decision = GateDecision(
        action="Opened",
        reason=f"Welcome{vip_note}, {user_name}",
        plate_number=plate_number,
        vehicle_id=vehicle_id,
        user_name=user_name,
    )
    _write_gate_log(supabase, decision, gate_type)
    return decision


# ---------------------------------------------------------------------------
# Private helpers
# ---------------------------------------------------------------------------

def _get_supabase_client() -> Client:
    """Return a service-role Supabase client (bypasses RLS)."""
    return create_client(
        current_app.config["SUPABASE_URL"],
        current_app.config["SUPABASE_SERVICE_KEY"],
    )


def _write_gate_log(supabase: Client, decision: GateDecision, gate_type: str) -> None:
    """
    Append a row to gate_logs. Errors are caught and logged but never
    propagated — a logging failure must never block the gate decision itself.
    """
    try:
        supabase.table("gate_logs").insert({
            "plate_number": decision.plate_number,
            "vehicle_id": decision.vehicle_id,
            "gate_type": gate_type,
            "action": decision.action,
            "reason": decision.reason,
        }).execute()
    except Exception:
        logger.exception("Failed to write gate log for plate %s", decision.plate_number)
