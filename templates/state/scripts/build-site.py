#!/usr/bin/env python3
"""Build the registrar's public site into _site/.

The parties come from the published register, deployment/public/register.json
(its wallet_relying_parties). Other inputs: deployment/public/*,
deployment/{ca,registrar}.pem, clients/<id>/*, site/layout.html, site/static/.

URL layout (deterministic, keyed by client id):
  /                          overview
  /ca.pem /registrar.pem     Access CA and registrar certificates
  /clients/                  every registered party
  /clients/index.json        the same, for machines
  /clients/<id>/             one party's page
  /clients/<id>/index.json   its registration, for machines
  /clients/<id>/wrpac.pem    access certificate
  /clients/<id>/chain.pem    access certificate + Access CA
  /clients/<id>/wrprc.jwt    registration certificate
  /clients/<id>/verifier_info.json  registrar dataset (parties that request credentials)

A revoked party keeps its page, marked revoked, with no certificate files.
The build fails if a party's wrpac.pem is not the certificate the register
records as current.
"""

import base64
import datetime
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys

OUT = "_site"
ID_RE = re.compile(r"^[a-z0-9][a-z0-9._-]{0,127}$")
REASONS = {
    0: "unspecified", 1: "key compromise", 2: "CA compromise", 3: "affiliation changed",
    4: "superseded", 5: "cessation of operation", 6: "certificate hold",
    9: "privilege withdrawn", 10: "AA compromise",
}
TOOL = '<a href="https://github.com/sirosfoundation/siros-wrpac-tool">siros-wrpac-tool</a>'


def die(msg):
    print(f"::error::{msg}", file=sys.stderr)
    sys.exit(1)


def esc(s):
    return html.escape(str(s), quote=True)


def pem_der(path):
    body = "".join(
        line for line in open(path).read().splitlines() if line and not line.startswith("-----")
    )
    return base64.b64decode(body)


def fingerprint(path):
    d = hashlib.sha256(pem_der(path)).hexdigest().upper()
    return ":".join(d[i:i + 2] for i in range(0, len(d), 2))


def openssl(path, flag):
    out = subprocess.run(
        ["openssl", "x509", "-in", path, "-noout", flag], capture_output=True, text=True, check=True
    ).stdout.strip()
    return out.split("=", 1)[1]


def norm_serial(s):
    return s.lower().lstrip("0") or "0"


def day(ts):
    return ts[:10] if ts else ""


def table(head, rows):
    th = "".join(f"<th>{h}</th>" for h in head)
    body = "\n".join(
        "      <tr>" + "".join(f"<td>{c}</td>" for c in r) + "</tr>" for r in rows
    )
    return (f"  <table>\n    <thead><tr>{th}</tr></thead>\n    <tbody>\n{body}\n"
            "    </tbody>\n  </table>")


def link(href, text=None):
    return f'<a href="{esc(href)}"><code>{esc(text or href.rsplit("/", 1)[-1])}</code></a>'


def current_entries(register):
    """One entry per client id: the non-superseded one, else the latest issued."""
    by_id = {}
    for e in register.get("wallet_relying_parties", []):
        cid = e.get("client_id")
        if not cid:
            continue
        if not ID_RE.match(cid):
            die(f"client id {cid!r} is not usable in a URL")
        prev = by_id.get(cid)
        rank = (not e.get("superseded", False), e.get("issued_at", ""))
        if prev is None or rank > (not prev.get("superseded", False), prev.get("issued_at", "")):
            by_id[cid] = e
    return dict(sorted(by_id.items()))


def main():
    host = open("CNAME").read().strip()
    base = f"https://{host}"
    layout = open("site/layout.html").read()
    build = f"Generated {datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ')} using {TOOL}"

    def page(path, title, content):
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        with open(path, "w") as f:
            f.write(layout.replace("{{title}}", esc(title))
                    .replace("{{build}}", build).replace("{{content}}", content))

    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    shutil.copytree("site/static", f"{OUT}/static")
    shutil.copy("CNAME", f"{OUT}/CNAME")
    open(f"{OUT}/.nojekyll", "w").close()

    have_deployment = os.path.isfile("deployment/public/register.json")
    if have_deployment:
        for name in sorted(os.listdir("deployment/public")):
            shutil.copy(f"deployment/public/{name}", f"{OUT}/{name}")
        for name in ("ca.pem", "registrar.pem"):
            shutil.copy(f"deployment/{name}", f"{OUT}/{name}")
        register = json.load(open("deployment/public/register.json"))
    else:
        register = {"wallet_relying_parties": []}

    clients = []
    for cid, e in current_entries(register).items():
        revoked = bool(e.get("revoked"))
        d = f"clients/{cid}"
        rec = {
            "id": cid, "name": e.get("name", ""), "identifier": e.get("identifier", ""),
            "status": "revoked" if revoked else "active",
            "serial": e.get("serial", ""), "issued_at": e.get("issued_at", ""),
            "not_after": e.get("not_after", ""), "entitlements": e.get("entitlements", []),
            "page": f"{base}/{d}/", "files": {},
        }
        if revoked:
            rec["revoked_at"] = e.get("revoked_at", "")
            rec["revocation_reason"] = REASONS.get(e.get("revocation_reason", 0), "unspecified")
        else:
            if not os.path.isfile(f"{d}/wrpac.pem"):
                die(f"{cid} is active in the register but {d}/wrpac.pem is missing")
            if norm_serial(openssl(f"{d}/wrpac.pem", "-serial")) != norm_serial(e.get("serial", "")):
                die(f"{d}/wrpac.pem is not the certificate the register records for {cid}")
            os.makedirs(f"{OUT}/{d}", exist_ok=True)
            names = ["wrpac.pem", "chain.pem", "wrprc.jwt", "verifier_info.json"]
            for name in names:
                if name == "chain.pem":
                    with open(f"{OUT}/{d}/chain.pem", "w") as f:
                        f.write(open(f"{d}/wrpac.pem").read() + open("deployment/ca.pem").read())
                elif os.path.isfile(f"{d}/{name}"):
                    shutil.copy(f"{d}/{name}", f"{OUT}/{d}/{name}")
                else:
                    continue
                rec["files"][name.split(".")[0]] = f"{base}/{d}/{name}"
            rec["wrpac_sha256"] = fingerprint(f"{d}/wrpac.pem")
        rec["files"]["ca"] = f"{base}/ca.pem"
        rec["files"]["registrar"] = f"{base}/registrar.pem"
        clients.append(rec)

    index = {"base_url": base, "clients": clients}
    os.makedirs(f"{OUT}/clients", exist_ok=True)
    with open(f"{OUT}/clients/index.json", "w") as f:
        json.dump(index, f, indent=2)
        f.write("\n")

    # One page per party.
    uses = {
        "wrpac": "Access certificate (WRPAC, ETSI TS 119 411-8)",
        "chain": "Access certificate followed by the Access CA: the chain to sign requests with",
        "wrprc": "Registration certificate (WRPRC, ETSI TS 119 475)",
        "verifier_info": "Registrar dataset for <code>verifier_info</code> (ETSI TS 119 472-2)",
        "ca": "Access CA certificate: verifies <code>wrpac.pem</code>",
        "registrar": "Registrar certificate: verifies <code>wrprc.jwt</code>",
    }
    for c in clients:
        d = f"clients/{c['id']}"
        os.makedirs(f"{OUT}/{d}", exist_ok=True)
        with open(f"{OUT}/{d}/index.json", "w") as f:
            json.dump(c, f, indent=2)
            f.write("\n")
        status = "Active"
        if c["status"] == "revoked":
            status = f"Revoked {esc(day(c.get('revoked_at')))} ({esc(c['revocation_reason'])})"
        reg = [
            ["<strong>Status</strong>", status],
            ["<strong>Identifier</strong>", f"<code>{esc(c['identifier'])}</code>"],
            ["<strong>Client id</strong>", f"<code>{esc(c['id'])}</code>"],
            ["<strong>WRPAC serial</strong>", f"<code>{esc(c['serial'])}</code>"],
            ["<strong>Issued</strong>", esc(day(c["issued_at"]))],
            ["<strong>Valid until</strong>", esc(day(c["not_after"]))],
        ]
        if c.get("wrpac_sha256"):
            reg.append(["<strong>WRPAC SHA-256</strong>",
                        f'<code style="font-size: 0.8em; word-break: break-all;">{c["wrpac_sha256"]}</code>'])
        if c["entitlements"]:
            reg.append(["<strong>Entitlements</strong>",
                        "<br>".join(f"<code>{esc(x)}</code>" for x in c["entitlements"])])
        files = [[link(url), uses[k]] for k, url in c["files"].items()]
        files.append([link(f"{base}/{d}/index.json"), "This registration as JSON"])
        intro = (f'  <h1>{esc(c["name"] or c["id"])}</h1>\n'
                 f'  <p class="subtitle">Wallet-relying party registered at {esc(host)}.</p>\n')
        if c["status"] == "revoked":
            intro += ("  <p>This registration is revoked. Its certificates are no longer published;"
                      " the revocation is in the CRL and the status list.</p>\n")
        content = (intro + "  <h2>Registration</h2>\n" + table(["Field", "Value"], reg)
                   + "\n  <h2>Downloads</h2>\n" + table(["File", "Use"], files))
        page(f"{OUT}/{d}/index.html", f"{c['name'] or c['id']} — {host}", content)

    # The list of parties, on its own page and on the overview.
    if clients:
        rows = [[f'<a href="/clients/{esc(c["id"])}/"><strong>{esc(c["name"] or c["id"])}</strong></a>',
                 f"<code>{esc(c['identifier'])}</code>",
                 "Active" if c["status"] == "active" else "Revoked",
                 esc(day(c["not_after"]))] for c in clients]
    else:
        rows = [["No parties are registered yet.", "", "", ""]]
    parties = table(["Party", "Identifier", "Status", "Valid until"], rows)
    page(f"{OUT}/clients/index.html", f"Registered parties — {host}",
         f"  <h1>Registered parties</h1>\n  <p class=\"subtitle\">Every wallet-relying party registered at {esc(host)}."
         f" The same list as JSON: {link('/clients/index.json', 'clients/index.json')}.</p>\n" + parties)

    anchors = []
    if have_deployment:
        for name, what in (("ca.pem", "Access CA"), ("registrar.pem", "Registrar")):
            anchors.append([f'<a href="/{name}" download><code>{name}</code></a> ({what})',
                            f'<code style="font-size: 0.8em; word-break: break-all;">{fingerprint("deployment/" + name)}</code>',
                            esc(openssl("deployment/" + name, "-enddate"))])
    files = sorted(os.listdir("deployment/public")) if have_deployment else []

    def pub(name, desc):
        return [link("/" + name), desc] if name in files else None

    revocation = [r for r in (
        pub("crl.der", "Certificate revocation list for access certificates (DER)"),
        pub("status-list.jwt", "Status list for registration certificates"),
        pub("register.json", "Public register of wallet-relying parties"),
    ) if r]
    lists = []
    if "lote.json" in files:
        lists.append([link("/lote.json") + (" &middot; " + link("/lote.json.jws") if "lote.json.jws" in files else ""),
                      'List of Trusted Entities (<a href="https://www.etsi.org/deliver/etsi_ts/119600_119699/119602/">ETSI TS 119 602</a>)'])
    if "tsl.xml" in files:
        lists.append([link("/tsl.xml"),
                      'Trust Status List (<a href="https://www.etsi.org/deliver/etsi_ts/119600_119699/119612/">ETSI TS 119 612</a>)'])

    about = ("Registrar and Access CA for wallet-relying parties: access certificates"
             " (WRPAC, ETSI TS 119 411-8) and registration certificates (WRPRC, ETSI TS 119 475).")
    if os.path.isfile("site/about.html"):
        about = open("site/about.html").read().strip()
    registry = os.environ.get("REGISTRY_REPO") or re.sub(r"-state$", "", os.environ.get("GITHUB_REPOSITORY", ""))
    content = (
        f"  <h1>{esc(host)}</h1>\n"
        f'  <p class="subtitle">{about}</p>\n'
        "  <h2>Registered Parties</h2>\n" + parties + "\n"
        "  <p>Each party's page is at <code>/clients/&lt;id&gt;/</code>, with its certificates at fixed paths"
        " below it: <code>wrpac.pem</code>, <code>chain.pem</code>, <code>wrprc.jwt</code> and"
        f" <code>verifier_info.json</code>. {link('/clients/index.json', 'clients/index.json')} lists every party.</p>\n"
    )
    if anchors:
        content += ("  <h2>Certificate Authority</h2>\n"
                    + table(["Certificate", "SHA-256 Fingerprint", "Valid Until"], anchors) + "\n")
    if revocation:
        content += "  <h2>Revocation and Status</h2>\n" + table(["File", "Content"], revocation) + "\n"
    if lists:
        content += "  <h2>Trust Lists</h2>\n" + table(["List", "Format"], lists) + "\n"
    if registry:
        content += ("  <h2>Registering</h2>\n"
                    f'  <p>Open a pull request at <a href="https://github.com/{esc(registry)}">{esc(registry)}</a>.'
                    " When it is merged and issued, the party's page appears at"
                    " <code>/clients/&lt;id&gt;/</code>.</p>")
    page(f"{OUT}/index.html", f"{host} — Wallet-Relying Party Registrar", content)


if __name__ == "__main__":
    main()
