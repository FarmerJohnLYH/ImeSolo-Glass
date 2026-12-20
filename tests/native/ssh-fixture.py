"""Isolated, key-only loopback endpoint for the disposable Remote-SSH desktop test."""
import asyncio
import base64
import os
from pathlib import Path
import re
import sys
import tempfile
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
                "os", "processor_architecture", "number_of_processors", "programdata", "programw6432",
                "commonprogramfiles", "commonprogramfiles(x86)", "userdomain", "public",
                "allusersprofile", "systemroot", "processor_identifier"}
        env = {k: v for k, v in os.environ.items() if k.lower() in keep}
        # One authenticated Remote-SSH bootstrap in a dedicated, empty,
        # loopback-only test job. The client supplies the complete script
        # then closes stdin. Avoid Windows PowerShell line-by-line REPL
        # semantics and remove the file as soon as the bootstrap exits.
        try:
            raw = await asyncio.wait_for(channel.stdin.read(), 30)
            if not 0 < len(raw) <= 1024 * 1024:
                raise ValueError("Invalid bootstrap size")
            text = raw.decode("utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig")
        except (TimeoutError, ValueError):
            event("invalid-input")
            channel.exit(1)
            return
        event("input-eof")
        home = Path(os.environ["USERPROFILE"])
        # Use a local UTF-8 BOM for Windows PowerShell 5.1. Never write the
        # bootstrap to the repository or a collected directory.
        with tempfile.NamedTemporaryFile(mode="w", dir=root, suffix=".ps1",
                                         encoding="utf-8-sig", newline="\r\n", delete=False) as out:
            out.write(text.replace("\r\n", "\n").replace("\r", "\n") + "\n")
            script = Path(out.name)
        pipe = asyncio.subprocess.PIPE
        try:
            child = await asyncio.create_subprocess_exec(
                str(exe), "-NoLogo", "-NoProfile", "-NonInteractive", "-File", str(script),
                stdin=asyncio.subprocess.DEVNULL, stdout=pipe, stderr=pipe, env=env, cwd=home,
                creationflags=0x08000000)
        except Exception:
            script.unlink(missing_ok=True)
            raise
        # Save only fixed diagnostic names, never commands, tokens or text.
        observed = set()

        def mark(name):
            if name not in observed:
                observed.add(name)
                event(name)

        async def deliver(src, dest, kind):
            while data := await src.read(4096):
                mark(kind)
                if re.search(rb"listeningon==[^=\r\n]+==", data.lower()):
                    mark("bound")
                for name, pattern in [
                    ("bootstrap", b": running"), ("download", b"download"),
                    ("extract", b"extract"), ("listen", b"listeningon=="),
                    ("installed", b"install"), ("failed", b"failed"),
                    ("tls", b"secure channel"), ("parse-error", b"parsererror"),
                    ("network-error", b"webexception"), ("missing", b"not recognized"),
                    ("permission", b"access is denied"), ("not-found", b"cannot find"),
                    ("policy", b"running scripts is disabled"), ("service", b"start-process"),
                    ("null-value", b"null-valued"), ("parameter", b"parameterbinding"),
                    ("invalid-operation", b"invalidoperation"), ("environment", b"env:"),
                    ("application-error", b"applicationfailed"), ("invalid-path", b"pathnotfound"),
                    ("connection-refused", b"connection refused"), ("I/O", b"ioexception"),
                    ("unsupported", b"not supported"), ("bad-argument", b"invalidargument")]:
                    if pattern in data.lower():
                        mark(name)
                dest.write(data)
                await dest.drain()

        tasks = [asyncio.create_task(coro) for coro in (
            deliver(child.stdout, channel.stdout, "stdout"),
            deliver(child.stderr, channel.stderr, "stderr"))]
        try:
            code = await child.wait()
            await asyncio.gather(*tasks, return_exceptions=True)
            mark("exit-ok" if code == 0 else "exit-failed")
            channel.exit(code)
        finally:
            script.unlink(missing_ok=True)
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
