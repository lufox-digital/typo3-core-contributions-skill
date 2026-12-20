# Reporting a Vulnerability to the TYPO3 Security Team

Load this before building anything for a report. The team's own pages decide channel, language and required content, and a package built first and checked against them afterwards misses them. Measured on 2026-12-20 against the live pages below; read them again, they change.

## Sources — read the files themselves, not a summary

- [Vulnerability Reporting Rules](https://typo3.community/contribute/teams-committees/security/vulnerability-reporting-rules) (published 2026-12-17, [explanation](https://news.typo3.com/article/new-vulnerability-reporting-rules-explained)) bind every report. The page states that reports which do not follow them "are closed without review". Read it before anything else; section [The reporting rules](#the-reporting-rules) lists what an agent gets wrong most often.
- `https://typo3.org/.well-known/security.txt` and `https://typo3.org/security.txt` redirect to `https://typo3.community/.well-known/security.txt`, so fetch with `curl -L`. The file holds `Contact`, `Encryption` (key URLs and an `openpgp4fpr:` fingerprint), `Preferred-Languages: en` and `Policy`. Print it whole: a filter on `Contact|Policy` hides `Encryption:` and `Preferred-Languages:`. Its PGP clear-signature fails `gpg --verify` (measured 2026-12-20), so take the fingerprint from the contact page below, not from the signature. The replacement file and its detached signature live in [TYPO3GmbH/content-typo3-universe](https://github.com/TYPO3GmbH/content-typo3-universe/tree/master/resources/markdown/security).
- The `Policy:` URL redirects to `https://typo3.community/contribute/teams-committees/security/security-in-typo3`, which links the reporting rules. Fetch with redirects followed (`curl -L`).
- The contact page, `https://typo3.community/contribute/teams-committees/security/contact-us`, states the key id and the complete fingerprint for encrypted mail.
- The public Bug Bounty Program is **discontinued** ([announcement](https://news.typo3.com/article/bug-bounty-program-discontinued)); its page, `https://typo3.community/contribute/teams-committees/security/bug-bounty-program`, now opens with "Bug Bounty Program Discontinued". Its former qualifying lists are history, not current reporting criteria. Reporting, review, coordinated disclosure, advisories, CVEs and credit continue. The root-relative links on the policy page belong to `typo3.community`; `typo3.org/contribute/…` answers 404.

## What the team asks for

- Send the report by e-mail to the address in `Contact`. Encrypted mail is offered ("You can send GPG/PGP encrypted emails …") with the key named in `Encryption`. Before encrypting, check that the fingerprint on the contact page equals the one in `security.txt`.
- A repository under the `TYPO3GmbH` GitHub organisation is no private channel: `site-intercept` and the organisation's `.github` repository have no `SECURITY.md` and private vulnerability reporting switched off (measured 2026-11-20). Before considering GitHub for any repository, check it with `gh api repos/<owner>/<repo>/private-vulnerability-reporting --jq .enabled`; when that answers `false`, the address in `Contact` is the channel, and a public issue never is.
- Write in English (`Preferred-Languages: en`).
- Required in every report: the affected TYPO3 and extension version, the required privileges, a CVSS vector and a proof of concept that reproduces on a fresh TYPO3 installation ([The reporting rules](#the-reporting-rules)). Saying that you do not want to be credited in the Security Bulletin is optional.
- Timeline the policy states: acknowledgement within 48 hours, a further response within 7 days. Nothing becomes public before a fix is released.
- Suggest a **CVSS v4.0** vector. Current advisories (TYPO3-EXT-SA-2026-*) carry a "Suggested CVSS v4.0" line and the team sets the official score, so give v4.0; add v3.1 only as a reference if you have it. The v4.0 score is a MacroVector lookup, not a formula — compute it offline with the `cvss` Python library (`security-audit` skill, `references/cvss-scoring.md`), never by hand.
- The team triages a high volume and **explicitly flags AI-generated reports** as the thing that slows them down. Keep every report terse, reproduced and patched, and do not send status inquiries while a case is open — the acknowledgement already states the timeline.
- When the finding belongs to a case you already opened, **reply inside that e-mail thread** and leave the `[Ticket#…]` subject intact, so everything stays one OTRS ticket; a new subject opens a second ticket and splits the case.
- Do not put the finding into a public branch, merge request or issue (`t3o-gitlab-workflow.md`, "Security findings do not go through git.typo3.org").

## The reporting rules

The [rules page](https://typo3.community/contribute/teams-committees/security/vulnerability-reporting-rules) is the authority; these are the parts an agent misses:

- **At most 5 open reports per reporter.** A report above the limit is rejected without review. Count the open cases before you send one.
- **One vulnerability per report.** Split a package with several findings into several e-mails.
- **Supported TYPO3 versions only**, according to the roadmap. Development branches are out of scope.
- **Demonstrated exploitation.** The proof runs on a TYPO3 installation with default configuration and shows the actual request and response. Code analysis alone is not accepted.
- **A person verifies and sends the report.** Fully automated submissions are not accepted. An agent prepares the package; the human reporter checks it and sends it.
- **Extensions:** in scope is what an unauthenticated visitor or a frontend user can exploit. A finding that needs backend authentication is in scope only when the proof shows privilege escalation to admin or system maintainer, remote code execution, SQL injection or an authentication bypass. Extensions below 5,000 TER or 15,000 Packagist downloads, and findings that need a non-default configuration, are out of scope and go to the extension maintainer.

## Is it in scope

Check the finding against [The reporting rules](#the-reporting-rules) first; a finding outside them is not sent. Say which role triggers the finding (anonymous visitor, frontend user, backend user, administrator). Do not judge scope from the lists on the discontinued bug bounty page.

Look for an existing advisory first: `https://packagist.org/api/security-advisories/?packages[]=<vendor/package>` and the TYPO3-EXT-SA list. Compare the advisory's affected range with the version you hold. An advisory for another defect in the same extension does not cover yours.

**State the affected version precisely.** Development branches are out of scope ([The reporting rules](#the-reporting-rules)). When the flaw lives only in a development branch (Composer `dev-master`, `vN.x-dev`) and no tagged release carries it, the Security Team does not take the report. For an extension, report it to its maintainer instead. For a tagged release, name the version and the exact commit, and name which other supported release is *not* affected.

## The package

Build for a reader who has nothing but the archive. The covering e-mail carries the one-line-per-finding summary, the suggested CVSS and any prior-ticket reference; the archive holds only the technical report, the patches and the tests. Meta addressed to the team inside the archive ("reported to you", "do not publish before a fix", a credit placeholder) is noise the reader does not need — credit is taken from the sender, so omit it unless you are declining it.

1. **One patch per affected version**, generated against the exact commit you tested, and `git apply --check` against a fresh clone of the tag.
2. **Two tests per finding**: one that shows the defect on the unpatched release, one that asserts the fixed behaviour. The second is red before the patch and green after it ([proving-a-test.md](proving-a-test.md)). For a *released* extension with no site to install, build those two tests as a standalone exploit harness that drives the controller directly: [security-proof-harness.md](security-proof-harness.md).
3. **Steps to reproduce on a fresh TYPO3 website**, run once on a local instance you control, never on a third party's system. The rules require a proof on a TYPO3 installation with default configuration, with the actual request and response. When the defect is in a TYPO3 *library or package* (for example `typo3/html-sanitizer`) whose exploit needs a non-default configuration — a custom `Behavior`, an opt-in builder — a fresh **default** site may not reproduce it, because the default path diverts the input before it reaches the vulnerable code (html-sanitizer: Core's `DefaultSanitizerBuilder` sends `<svg>` to `SvgSanitizer`, not the allowlist). Such a finding does not meet the rules. Do not manufacture a default-site reproduction that does not exist: state that the default configuration does not reach it, and let the human reporter decide whether and where to report it.
4. **Permalinks to commits, not tags.** Take the commit Packagist records for the version (`source.reference`), compare it with `git ls-remote <repo> 'refs/tags/<version>^{}'`, fetch each cited file at that commit and assert that the cited line holds the cited token.
5. **Verify the archive as it is received**: unpack it into an empty directory, follow its README word for word, run its tests, and compare the file list with the expected list. A tool that runs inside the package directory can add files; `qsv`, for example, writes cache files next to a CSV (the `data-tools` skill, `references/csv-processing.md`).
6. **Check that the mail service accepts the archive.** Gmail refuses to attach an archive that contains a blocked file type anywhere inside it ([File types blocked in Gmail](https://support.google.com/mail/answer/6590)); a single `.js` file rejects the whole `.zip` ("Blocked for security reasons"), while `.php` passes. List the archive's contents against that page before sending. Rename a blocked file to `<name>.js.txt` and say in the README that the recipient renames it back before running it. Then rebuild the archive and verify the rebuilt one as in step 5.
7. **Scan the text for local paths, user names and session ids** before it leaves.
8. **English throughout**, including the column headers of any CSV.

## The covering e-mail

Keep the e-mail body short. The team triages many reports and decides fast, and a long, exhaustive body reads as AI-generated filler that works against the report. Put the mechanism, the impact, the CVSS score, the affected versions and a one-line workaround in a few short paragraphs; move every detail — the full write-up, the reproduction, the permalinks, the patch descriptions and the test evidence — into the attached files, and do not restate the attachment in the body. Leave out anything the reader does not need in order to act: your own fork, an unpublished advisory of your own, or a credit instruction stay out of the body unless the policy asks for them.
