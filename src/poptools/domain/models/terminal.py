"""Terminal group layout saved between workbench sessions."""

from pydantic import BaseModel, Field, StrictBool, field_validator

TERMINAL_GROUP_COLORS = ("slate", "blue", "red", "amber", "green", "pink", "purple", "teal")


class TerminalTabSpec(BaseModel):
    title: str | None = None
    directory: str = ""
    active: StrictBool = False

    @field_validator("directory")
    @classmethod
    def validate_directory(cls, value: str) -> str:
        if "\x00" in value:
            raise ValueError("A working directory cannot contain a null character")
        return value


class TerminalGroupSpec(BaseModel):
    title: str = ""
    color: str = TERMINAL_GROUP_COLORS[0]
    tabs: list[TerminalTabSpec] = Field(default_factory=list)

    @field_validator("title")
    @classmethod
    def limit_title(cls, value: str) -> str:
        return value[:60]

    @field_validator("color", mode="before")
    @classmethod
    def restore_color(cls, value: object) -> str:
        return value if isinstance(value, str) and value in TERMINAL_GROUP_COLORS else "slate"
