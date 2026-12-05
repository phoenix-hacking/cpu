# Source-format audit

Audited on 2026-12-05. **The ROB PDF and DOCX exports add no substantive content beyond the revised Markdown report. The eleven web archives contain topic labels only.** No curriculum change is required solely because these additional file formats are present.

## ROB report versions and export equivalence

The revised source is `OOO CPU/ROB_Retirement_Recovery.md`, titled *ROB, Retirement, and Recovery*. Its PDF and DOCX are exports of that revision. The separately extracted *ROB Retirement and Recovery in Out-of-Order Processors* is an earlier, substantively different report and remains a separate reviewed source in the [memory-source ledger](source-read-memory.md#rob).

The entire PDF extraction was read, lines 1–1,381, covering all 30 pages, and the entire DOCX extraction was read, lines 1–708. A truncated combined display was covered by rereading DOCX lines 300–370 and PDF lines 1–35. Comparison covered all thirteen numbered sections, Appendix A, tables, worked examples, equations, verification recommendations, and the 29-item bibliography.

The PDF adds a contents page, page numbers, repeated table headings, and 48 numbered citation footnotes. The DOCX extraction adds contents entries and splits emphasized runs into separate lines. Its package contains the same 48 citation footnotes; the main-body text extraction omits those footnote calls and bodies. Both exports display bibliography links as “Original source,” where Markdown contains URLs.

After excluding these presentation/citation elements, removing Markdown delimiters and code-fence labels, representing each bibliography URL by its displayed link label, and tokenizing case-insensitively into letters and numbers, **all three main texts and bibliographies produce the same ordered sequence of 12,497 tokens**. The comparison retains numerical values and section numbers; it is stronger than a title or section-count comparison. The normalized sequence has SHA-256:

`7d5c402af3778598355c9da6625b722a37fc8dfbaf4e5f86abf452b3d27175ec`

This establishes text-content equivalence under the stated normalization, not byte identity or a visual-layout review. The citation footnotes restate references already identified in the revised source; they introduce no additional design mechanism or architectural requirement.

The revised report strengthens the original report's treatment of validation versus completion, instruction groups versus physical entries, reverse undo versus forward reconstruction, free-list recovery races, nested redirects, vector restart, resource lifetimes, and the limits of vendor evidence. Those are revision-level teaching improvements already available in the revised Markdown. They do not constitute extra material unique to the exports. The original report's generic divide-by-zero exception example must still be adapted to RISC-V semantics, as recorded in the earlier review.

### Exact reviewed files

Paths are relative to the supplied `source_material` directory. Counts describe these snapshots; line counts include final unterminated text lines. Binary formats have no text-line count.

| File | Bytes | Lines / pages | SHA-256 |
|---|---:|---|---|
| `OOO CPU/ROB_Retirement_Recovery.md` | 88,792 | 734 lines | `4b348a242d186f30e1f74a3afe8ec99d09c6bc4bc8c41678c37adb239063548c` |
| `OOO CPU/ROB_Retirement_Recovery.pdf` | 518,016 | 30 pages | `c098bb7fa5127c2aa1cb06702437de435845eee4990a374a62633996851ce4af` |
| `OOO CPU/ROB_Retirement_Recovery.docx` | 79,691 | — | `c184176555b60392e2c8ea6d3beb48ee4b5702d3c18c6e83b797fc52564a8850` |
| `extracted/ROB_Retirement_Recovery.txt` | 92,768 | 1,381 lines | `39b99376c0a25df09facef1b8bde9d235c4b75db4e9f568fde7522e17c697bff` |
| `extracted/ROB_Retirement_Recovery-docx.txt` | 86,706 | 708 lines | `0bc2492768895d19948a9f3f160effa4c6dc7c90cacb6ca81d4192fd6c159193` |
| `extracted/reports/rob-retirement-and-recovery-in-out-of-order-processors.md` | 78,301 | 1,057 lines | `4fd07164659d057f8d41b2c3a7e14a87b9da8f3868877b0eb0e6ebeb868d7da4` |

## Web archives

Every `.webarchive` under `OOO CPU/` was decoded as an Apple binary property list. Each has exactly one top-level key, `WebMainResource`, with no subresources or subframes. Parsing its complete HTML payload finds one `body` and one `strong` element. The only visible text is the topic label below; there are no report paragraphs, scripts, embedded figures, or linked resource bodies.

These are title-only HTML fragments, rather than complete saved reports. The bold labels are not semantic HTML heading tags. One container, `7c69a591a7252688cfca87c0a54ac162a4a03c76.webarchive`, declares `application/x-webarchive` as its main-resource MIME type, although the resource data is still the same kind of HTML fragment. The other ten declare `text/html`.

| Archive | Container / HTML bytes | Sole visible label | SHA-256 of container |
|---|---:|---|---|
| `046482908c3e44e380d8bd44d803496dcd45d4f7.webarchive` | 1,137 / 885 | Scalar execution units and AGUs | `7ac10ac163c2ae859c0637ca585377a8acddb778591317705dea59f33d467cbc` |
| `4b43cba46756489e395cda0acaa54bf42477d5ff.webarchive` | 1,143 / 891 | Decode, fusion, and decoded-op caches | `486031a09f8c5808c0436d99075c61af1e23034b873a0263f59c33127762d7ff` |
| `7c69a591a7252688cfca87c0a54ac162a4a03c76.webarchive` | 1,400 / 912 | Decoupled instruction fetching and instruction prefetching | `35c3bba5e5aa6dade24c7b018105e359afd9a6a832a9aaf00b151e901c220d15` |
| `a23c19945a011ae756895c198227b9bc908727cb.webarchive` | 1,148 / 896 | Instruction scheduling, wakeup, and select | `57f1319add116428352c843e84939f177d432468e3c80cba2685a75f4c3c11fb` |
| `a533e134b14e35f03929a622a77545eeb3b98e78.webarchive` | 1,153 / 901 | Branch direction, target, and return prediction | `9e04bb2c3614cb0769008c3e99db3949dba4bf1baa8522e98f580a0ac6a4b2df` |
| `a72a2e846b5c65aeecd4770c2ad5da7a91c799cf.webarchive` | 1,154 / 902 | Register renaming and physical-register lifetime | `b03cfb9c62f1563439fe4a5fe9491518005ada549de53ce416070fada565d895` |
| `a7309af2dbab70c7cc8c0ee3acba2b4da7b6b496.webarchive` | 1,149 / 897 | Value prediction and runahead/pre-execution | `8df3f2190450a8a6c2ed072afafd58166c25255b25638fb74381da7fadc83734` |
| `c1bece5139644ec7690f28130b9016e569d7d1f1.webarchive` | 1,164 / 912 | Decoupled instruction fetching and instruction prefetching | `c97df2428dd141634d4ddb4c872472cc5e0288a566318675746b5ba35dee197b` |
| `d678b5fbfd57428969e7c2dfed6d5859f40541dc.webarchive` | 1,135 / 883 | ROB, retirement, and recovery | `d01b01f21e82d00c0ed73c024ab28dabece68b18a7cb9d962bf66b7a48944683` |
| `d6caa76cebf1ce142370a9ec9a389d509e3eb844.webarchive` | 1,159 / 907 | Physical register files, operand delivery, and bypass | `632f97ef1588c7b2e8fab7aad250130377fb3586e555a2b3ea57e085e76735cb` |
| `eb11a9f467a6bcc31189f953adac06c7f2bbd0ed.webarchive` | 1,144 / 892 | FP, SIMD, vector, and matrix execution | `989b84d16046b3a5098e6d4cd1971c621d959f6cfc200787cc934f44a3fefc98` |

There are eleven archive containers and ten distinct topic labels. The two instruction-fetch labels repeat the same topic, while their HTML serialization and container metadata differ. Technical coverage comes from the corresponding full supplied reports; these fragments supply no additional teaching content.
