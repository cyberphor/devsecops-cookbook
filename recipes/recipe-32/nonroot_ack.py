from harbor.environments.ack import ACKEnvironment


class NonRootACKEnvironment(ACKEnvironment):
    """Use the trial container's UID for Harbor's root housekeeping requests."""

    def _resolve_user(self, user: str | int | None) -> str | int | None:
        # ACK uses su for explicit users. UID 1000 already owns the trial files.
        resolved = super()._resolve_user(user)
        return None if resolved == "root" else resolved
