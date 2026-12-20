"""Isolated, key-only loopback endpoint for the disposable Remote-SSH desktop test."""
import asyncio
import base64
import os
from pathlib import Path
import re
import sys
import asyncssh


async def serve(root: Path, doc: Path):
    # A fresh host, one ephemeral client key and a private known_hosts for each run.
    server_key = asyncssh.generate_private_key("ssh-ed25519")
    client = asyncssh.generate_private_key("ssh-ed25519")
    client.write_private_key(root / "identity")
    (root / "identity").chmod(0o600)
    public = client.convert_to_public()

    def event(kind):
        with (root / "events").open("a", encoding="ascii") as f:
            print(kind, file=f)

    class Loopback(asyncssh.SSHServer):
        def public_key_auth_supported(self):
            return True

        def validate_public_key(self, username, key):
            return username == "imeqa" and key == public

        def auth_completed(self):
            event("authenticated")

        def connection_requested(self, dest_host, dest_port, orig_host, orig_port):
            if dest_host not in ("localhost", "127.0.0.1", "::1") or not 1024 < dest_port < 65536:
                return False
            event("local-forward")
            return True

    async def handle(channel):
        cmd = (channel.command or "").strip().lower()
        if cmd == "ime-read":
            # No arbitrary file name or path is taken from the client.
            channel.stdout.write(base64.b64encode(doc.read_bytes()) + b"\n")
            event("read")
            channel.exit(0)
            return
        # Only the extension's Windows bootstrap is needed. No interactive shell,
        # password login, global configuration or externally reachable socket.
        if (sys.platform != "win32" or not re.fullmatch(
                r"powershell(?:\.exe)?(?:\s+-(?:nologo|noprofile|noninteractive))*", cmd)):
            event("unsupported-command")
            channel.exit(126)
            return
        event("powershell")
        exe = Path(os.environ["SystemRoot"], "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
        # The test profile needs no workflow keys, repository credentials or third-party tokens.
        keep = {"path", "pathext", "userprofile", "username", "home", "appdata", "localappdata",
                "programfiles", "programfiles(x86)", "systemdrive", "systemroot", "windir",
                "homedrive", "homepath", "computername", "temp", "tmp", "comspec", "psmodulepath",
                "os", "processor_architecture", "number_of_processors", "programdata"}
        env = {k: v for k, v in os.environ.items() if k.lower() in keep}
        pipe = asyncio.subprocess.PIPE
        child = await asyncio.create_subprocess_exec(
            str(exe), "-NoProfile",
            stdin=pipe, stdout=pipe, stderr=pipe, env=env, cwd=doc.parent,
            creationflags=0x08000000)  # CREATE_NO_WINDOW: never activate a console
        # Reproduce the plain PowerShell stdin/stdout used by Windows
        # OpenSSH, including banner and prompt. Some VS Code bootstraps wait
        # for initial output before sending more commands. Never log commands,
        # terminal output, server addresses or connection tokens.
        observed = set()

        def mark(name):
            if name not in observed:
                observed.add(name)
                event(name)

        async def feed():
            while data := await channel.stdin.read(4096):
                mark("input")
                child.stdin.write(data)
                await child.stdin.drain()
            mark("input-eof")
            child.stdin.close()

        async def deliver(src, dest, kind):
            while data := await src.read(4096):
                mark(kind)
                for name, pattern in [
                    ("bootstrap", b": running"), ("download", b"download"),
                    ("extract", b"extract"), ("listen", b"listeningon=="),
                    ("installed", b"install"), ("failed", b"failed"),
                    ("tls", b"secure channel"), ("parse-error", b"parsererror"),
                    ("network-error", b"webexception"), ("missing", b"not recognized"),
                    ("permission", b"access is denied")]:
                    if pattern in data.lower():
                        mark(name)
                dest.write(data)
                await dest.drain()

        tasks = [asyncio.create_task(coro) for coro in (
            feed(), deliver(child.stdout, channel.stdout, "stdout"),
            deliver(child.stderr, channel.stderr, "stderr"))]
        try:
            code = await child.wait()
            await asyncio.gather(*tasks[1:], return_exceptions=True)
            mark("exit-ok" if code == 0 else "exit-failed")
            channel.exit(code)
        finally:
            for task in tasks:
                task.cancel()
            await asyncio.gather(*tasks, return_exceptions=True)
            if child.returncode is None:
                child.terminate()
                await child.wait()

    async with asyncssh.listen("127.0.0.1", 0, server_factory=Loopback, server_host_keys=[server_key],
                               process_factory=handle, encoding=None, allow_pty=False,
                               agent_forwarding=False, x11_forwarding=False) as listener:
        port = listener.get_port()
        (root / "known_hosts").write_bytes(f"[127.0.0.1]:{port} ".encode() + server_key.export_public_key())
        cfg = f"""Host imeqa
  HostName 127.0.0.1
  User imeqa
  Port {port}
  IdentityFile "{root.as_posix()}/identity"
  IdentitiesOnly yes
  BatchMode yes
  UserKnownHostsFile "{root.as_posix()}/known_hosts"
  StrictHostKeyChecking yes
  ConnectTimeout 10
"""
        (root / "config").write_text(cfg, encoding="utf-8")
        (root / "ready").touch()
        for _ in range(420):
            if (root / "stop").exists():
                return
            await asyncio.sleep(1)


if __name__ == "__main__":
    if sys.platform != "win32" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
        raise SystemExit("An isolated Windows runner is required")
    folder, target = (Path(p).resolve(strict=True) for p in sys.argv[1:])
    if (folder.parent != Path(os.environ["RUNNER_TEMP"]).resolve() or not folder.name.startswith("ime-ssh-")
            or target.parent != folder / "remote" or not re.fullmatch(r"[a-f0-9]{32}\.txt", target.name)):
        raise SystemExit("Unexpected fixture paths")
    asyncio.run(serve(folder, target))
