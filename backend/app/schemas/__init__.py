from __future__ import annotations
from pydantic import BaseModel, Field, field_validator, model_validator


class PlateRecognizeRequest(BaseModel):
    image: str | None = Field(default=None)
    plate_number: str | None = Field(default=None)

    @field_validator("plate_number", mode="before")
    @classmethod
    def normalize_plate(cls, v):
        return v.strip().upper() if v else None

    @model_validator(mode="after")
    def require_one_of(self):
        if not self.image and not self.plate_number:
            raise ValueError("Either 'image' or 'plate_number' must be provided")
        return self


class PlateRecognizeResponse(BaseModel):
    plate_number: str | None
    confidence: float
    method: str


class GateCheckRequest(BaseModel):
    plate_number: str = Field(..., min_length=2, max_length=20)
    gate_type: str = Field(...)

    @field_validator("plate_number", mode="before")
    @classmethod
    def normalize_plate(cls, v):
        return v.strip().upper()

    @field_validator("gate_type", mode="before")
    @classmethod
    def validate_gate_type(cls, v):
        v = v.strip().capitalize()
        if v not in ("Entry", "Exit"):
            raise ValueError("gate_type must be 'Entry' or 'Exit'")
        return v


class GateCheckResponse(BaseModel):
    action: str
    reason: str
    plate_number: str
    vehicle_id: str | None = None
    user_name: str | None = None


class GeofenceRequest(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    user_id: str = Field(..., min_length=1)


class GeofenceResponse(BaseModel):
    is_inside: bool
    distance_m: float
    radius_m: float