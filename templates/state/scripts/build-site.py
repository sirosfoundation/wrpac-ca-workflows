#!/usr/bin/env python3
"""Build the registrar's public site into _site/.

The parties come from the published register, deployment/public/register.json
(its wallet_relying_parties). Other inputs: deployment/public/*,
deployment/{ca,registrar}.pem, clients/<id>/*, trust-lists/ (tsl-tool's
output), site/layout.html, site/static/, and optionally site/about.html.

The site is four tabs, each a page at a fixed URL:
  /                          Clients: every registered party (also /clients/)
  /ca/                       Certificate Authority: the Access CA and registrar certificates
  /trust-lists/              Trust Lists: the ETSI TS 119 602 LoTEs naming them
  /revocation/               Revocation: CRL, status list, public register

Files, keyed by client id:
  /ca.pem /registrar.pem     Access CA and registrar certificates
  /clients/index.json        every party, for machines
  /clients/<id>/             one party's page
  /clients/<id>/index.json   its registration, for machines
  /clients/<id>/wrpac.pem    access certificate
  /clients/<id>/chain.pem    access certificate + Access CA
  /clients/<id>/wrprc.jwt    registration certificate
  /clients/<id>/verifier_info.json  registrar dataset (parties that request credentials)
  /trust-lists/<list>.{json,json.jws,xml}  each trust list tsl-tool published
  /trust-lists/signer.pem    the certificate the lists are signed with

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
LIST_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.(json|json\.jws|xml)$")
REASONS = {
    0: "unspecified", 1: "key compromise", 2: "CA compromise", 3: "affiliation changed",
    4: "superseded", 5: "cessation of operation", 6: "certificate hold",
    9: "privilege withdrawn", 10: "AA compromise",
}
LOTE_TYPES = {
    "http://uri.etsi.org/19602/LoTEType/EUWRPACProvidersList": "WRPAC providers (Annex F)",
    "http://uri.etsi.org/19602/LoTEType/EUWRPRCProvidersList": "WRPRC providers (Annex G)",
    "http://uri.etsi.org/19602/LoTEType/EURegistrarsAndRegistersList": "Registrars and registers (Annex I)",
}
TOOL = '<a href="https://github.com/sirosfoundation/siros-wrpac-tool">siros-wrpac-tool</a>'
# What the CA's own tool used to publish as trust lists. Trust lists now come
# from tsl-tool (trust-lists/); a stale copy in deployment/public is not served.
RETIRED = ("lote.json", "lote.json.jws", "lote.jws", "tsl.xml")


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


def small_code(s):
    return f'<code style="font-size: 0.8em; word-break: break-all;">{esc(s)}</code>'


def lang_value(items):
    """The English (else first) value of a TS 119 602 multilingual list."""
    if not isinstance(items, list) or not items:
        return ""
    for i in items:
        if isinstance(i, dict) and i.get("lang", i.get("language", "")).startswith("en"):
            return i.get("value", "")
    return items[0].get("value", "") if isinstance(items[0], dict) else ""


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


def trust_lists():
    """The lists in trust-lists/, grouped by name: {name: {"formats": [...], "info": {...}}}."""
    lists = {}
    if not os.path.isdir("trust-lists"):
        return lists
    for f in sorted(os.listdir("trust-lists")):
        m = LIST_RE.match(f)
        if not m:
            continue
        name = f[: -len(m.group(1)) - 1]
        lists.setdefault(name, {"formats": [], "info": {}})["formats"].append(m.group(1))
    for name, t in lists.items():
        if "json" not in t["formats"]:
            continue
        try:
            doc = json.load(open(f"trust-lists/{name}.json"))
        except ValueError as e:
            die(f"trust-lists/{name}.json is not JSON: {e}")
        lote = doc.get("LoTE", doc)
        info = lote.get("ListAndSchemeInformation", {})
        t["info"] = {
            "scheme": lang_value(info.get("SchemeName")),
            "type": info.get("LoTEType", ""),
            "next": info.get("NextUpdate", ""),
            "sequence": info.get("LoTESequenceNumber", ""),
            "entities": len(lote.get("TrustedEntitiesList") or []),
        }
    return lists


def main():
    host = open("CNAME").read().strip()
    base = f"https://{host}"
    layout = open("site/layout.html").read()
    build = f"Generated {datetime.datetime.now(datetime.UTC).strftime('%Y-%m-%dT%H:%M:%SZ')} using {TOOL}"
    lists = trust_lists()

    tabs = [("clients", "/", "Clients"), ("ca", "/ca/", "Certificate Authority")]
    if lists:
        tabs.append(("trust-lists", "/trust-lists/", "Trust Lists"))
    tabs.append(("revocation", "/revocation/", "Revocation"))

    def tabbar(active):
        return "\n".join(
            f'      <a href="{href}"' + (' class="active" aria-current="page"' if key == active else "")
            + f">{label}</a>" for key, href, label in tabs)

    def page(path, title, active, content):
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        with open(path, "w") as f:
            f.write(layout.replace("{{title}}", esc(title)).replace("{{tabs}}", tabbar(active))
                    .replace("{{build}}", build).replace("{{content}}", content))

    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    shutil.copytree("site/static", f"{OUT}/static")
    shutil.copy("CNAME", f"{OUT}/CNAME")
    open(f"{OUT}/.nojekyll", "w").close()

    have_deployment = os.path.isfile("deployment/public/register.json")
    files = []
    if have_deployment:
        for name in sorted(os.listdir("deployment/public")):
            if name in RETIRED or not os.path.isfile(f"deployment/public/{name}"):
                continue
            shutil.copy(f"deployment/public/{name}", f"{OUT}/{name}")
            files.append(name)
        for name in ("ca.pem", "registrar.pem"):
            shutil.copy(f"deployment/{name}", f"{OUT}/{name}")
        register = json.load(open("deployment/public/register.json"))
    else:
        register = {"wallet_relying_parties": []}

    # ── Parties ──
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
            for name in ["wrpac.pem", "chain.pem", "wrprc.jwt", "verifier_info.json"]:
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

    os.makedirs(f"{OUT}/clients", exist_ok=True)
    with open(f"{OUT}/clients/index.json", "w") as f:
        json.dump({"base_url": base, "clients": clients}, f, indent=2)
        f.write("\n")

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
            reg.append(["<strong>WRPAC SHA-256</strong>", small_code(c["wrpac_sha256"])])
        if c["entitlements"]:
            reg.append(["<strong>Entitlements</strong>",
                        "<br>".join(f"<code>{esc(x)}</code>" for x in c["entitlements"])])
        dl = [[link(url), uses[k]] for k, url in c["files"].items()]
        dl.append([link(f"{base}/{d}/index.json"), "This registration as JSON"])
        intro = (f'  <h1>{esc(c["name"] or c["id"])}</h1>\n'
                 f'  <p class="subtitle">Wallet-relying party registered at {esc(host)}.</p>\n')
        if c["status"] == "revoked":
            intro += ("  <p>This registration is revoked. Its certificates are no longer published;"
                      " the revocation is in the CRL and the status list.</p>\n")
        content = (intro + "  <h2>Registration</h2>\n" + table(["Field", "Value"], reg)
                   + "\n  <h2>Downloads</h2>\n" + table(["File", "Use"], dl))
        page(f"{OUT}/{d}/index.html", f"{c['name'] or c['id']} — {host}", "clients", content)

    # ── Clients tab (/ and /clients/) ──
    about = ("Registrar and Access CA for wallet-relying parties: access certificates"
             " (WRPAC, ETSI TS 119 411-8) and registration certificates (WRPRC, ETSI TS 119 475).")
    if os.path.isfile("site/about.html"):
        about = open("site/about.html").read().strip()
    registry = os.environ.get("REGISTRY_REPO") or re.sub(r"-state$", "", os.environ.get("GITHUB_REPOSITORY", ""))
    if clients:
        rows = [[f'<a href="/clients/{esc(c["id"])}/"><strong>{esc(c["name"] or c["id"])}</strong></a>',
                 f"<code>{esc(c['identifier'])}</code>",
                 "Active" if c["status"] == "active" else "Revoked",
                 esc(day(c["not_after"]))] for c in clients]
    else:
        rows = [["No parties are registered yet.", "", "", ""]]
    content = (
        f"  <h1>{esc(host)}</h1>\n"
        f'  <p class="subtitle">{about}</p>\n'
        "  <h2>Registered Parties</h2>\n"
        + table(["Party", "Identifier", "Status", "Valid Until"], rows) + "\n"
        "  <p>Each party's page is at <code>/clients/&lt;id&gt;/</code>, with its certificates at fixed paths"
        " below it: <code>wrpac.pem</code>, <code>chain.pem</code>, <code>wrprc.jwt</code> and"
        f" <code>verifier_info.json</code>. {link('/clients/index.json', 'clients/index.json')} lists every party.</p>\n"
    )
    if registry:
        content += ("  <h2>Registering</h2>\n"
                    f'  <p>Open a pull request at <a href="https://github.com/{esc(registry)}">{esc(registry)}</a>.'
                    " When it is merged and issued, the party's page appears at"
                    " <code>/clients/&lt;id&gt;/</code>.</p>")
    page(f"{OUT}/index.html", f"{host} — Wallet-Relying Party Registrar", "clients", content)
    page(f"{OUT}/clients/index.html", f"Registered parties — {host}", "clients", content)

    # ── Certificate Authority tab ──
    content = (
        "  <h1>Certificate Authority</h1>\n"
        '  <p class="subtitle">The certificates every party\'s certificates chain to.'
        " Their keys are held in a hardware security module.</p>\n"
    )
    if have_deployment:
        rows = []
        for name, what, use in (
            ("ca.pem", "Access CA", "Issues access certificates (WRPAC) and signs the CRL"),
            ("registrar.pem", "Registrar", "Issues registration certificates (WRPRC) and signs the status list"),
        ):
            p = "deployment/" + name
            rows.append([f'<a href="/{name}" download><code>{name}</code></a>',
                         f"<strong>{what}</strong><br>{esc(openssl(p, '-subject'))}",
                         use, small_code(fingerprint(p)), esc(openssl(p, "-enddate"))])
        content += table(["Certificate", "Subject", "Role", "SHA-256 Fingerprint", "Valid Until"], rows)
    else:
        content += "  <p>The CA has not been set up yet.</p>"
    page(f"{OUT}/ca/index.html", f"Certificate Authority — {host}", "ca", content)

    # ── Trust Lists tab ──
    if lists:
        os.makedirs(f"{OUT}/trust-lists", exist_ok=True)
        rows = []
        for name, t in lists.items():
            for fmt in t["formats"]:
                shutil.copy(f"trust-lists/{name}.{fmt}", f"{OUT}/trust-lists/{name}.{fmt}")
            i = t["info"]
            kind = LOTE_TYPES.get(i.get("type", ""), i.get("type", ""))
            rows.append([f"<strong>{esc(i.get('scheme') or name)}</strong><br>{esc(kind)}",
                         esc(i.get("entities", "")), esc(day(i.get("next", ""))),
                         " &middot; ".join(link(f"/trust-lists/{name}.{fmt}") for fmt in t["formats"])])
        content = (
            "  <h1>Trust Lists</h1>\n"
            '  <p class="subtitle"><a href="https://www.etsi.org/deliver/etsi_ts/119600_119699/119602/">ETSI TS 119 602</a>'
            " Lists of Trusted Entities naming this registrar's certificates, built and signed with"
            ' <a href="https://github.com/sirosfoundation/g119612">tsl-tool</a>. A relying party anchors access'
            " certificates in the WRPAC providers list and registration certificates in the WRPRC providers list.</p>\n"
            + table(["List", "Entities", "Next Update", "Files"], rows) + "\n"
        )
        if os.path.isfile("trust-lists/signer.pem"):
            shutil.copy("trust-lists/signer.pem", f"{OUT}/trust-lists/signer.pem")
            p = "trust-lists/signer.pem"
            content += (
                "  <h2>List Signer</h2>\n"
                "  <p>The signed lists (<code>.json.jws</code> and <code>.xml</code>) verify against this certificate.</p>\n"
                + table(["Certificate", "SHA-256 Fingerprint", "Valid Until"],
                        [[f'<a href="/trust-lists/signer.pem" download><code>signer.pem</code></a>',
                          small_code(fingerprint(p)), esc(openssl(p, "-enddate"))]])
            )
        page(f"{OUT}/trust-lists/index.html", f"Trust Lists — {host}", "trust-lists", content)

    # ── Revocation tab ──
    def pub(name, desc):
        return [link("/" + name), desc] if name in files else None

    rows = [r for r in (
        pub("crl.der", "Certificate revocation list for access certificates (DER)"),
        pub("status-list.jwt", "Status list for registration certificates (Token Status List)"),
        pub("register.json", "Public register of wallet-relying parties, revoked ones included"),
    ) if r]
    content = ("  <h1>Revocation</h1>\n"
               '  <p class="subtitle">Revocation data, re-signed at least weekly.</p>\n')
    content += table(["File", "Content"], rows) if rows else "  <p>Nothing is published yet.</p>"
    page(f"{OUT}/revocation/index.html", f"Revocation — {host}", "revocation", content)


if __name__ == "__main__":
    main()
