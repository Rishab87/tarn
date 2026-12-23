# License keys

Tarn is sold from version 0.5.0, in two tiers, each one payment. Anyone who had set Tarn up before that keeps it free. There is no trial and no account.

| Tier (`LicenseTier`) | Dodo product | Macs | Price |
|---|---|---|---|
| `tarn` | `tarn` | 1 | $19.99 |
| `threeMacs` | `tarn (3 Macs)` | up to 3 | $34.99 |

They differ only in how many Macs the key is for, so Tarn tells them apart by product id alone; `LicenseRecord.tier` remembers which. Both include updates. The terms, and the home page's answer on updates, say a later major version, such as 2.0, may be a paid upgrade; nothing in the app checks versions.

## Who may use Tarn

`License.status` in `Tarn/Model/License.swift`, from `license.json` in Tarn's data folder:

| Status | When |
|---|---|
| `ownedBefore` | Tarn was set up on this Mac before the sale began (`TARN_PAID_SINCE`), or a backup from before then was restored |
| `paid` | A key is active on this Mac; `tier` says which product it came from |
| `needsKey` | Neither |

- Without a key, setup stops at the key screen, before the model download. On a Mac that was set up and lost its key (removed or refunded), new answers stop. Chats can still be read and backed up.
- `AppModel.mayWork` is asked wherever new AI work starts. `ensureEngine` is the backstop.

- The date matters because an old free version can still turn up somewhere: installing it after the sale began and then updating asks for a key. The date comes from Tarn's data folder or its first model download, whichever is older.

## Buying

Nobody has to paste a key.

- **From inside Tarn:** Buy Tarn opens `/buy/app`, which goes to the `tarn` checkout. The app sells only that tier; tarn for 3 Macs is on the home page's price list. After paying, the browser lands on `/unlock`, which opens `tarn://activate?key=...`, and Tarn activates itself.
- **From the website:** `/buy` or `/buy/3-macs` goes to that tier's checkout, then `/thanks` downloads Tarn. On first launch, “I already bought it” opens `/unlock`, which hands over the key. The Unlock button on `/thanks` does the same.
- **On a phone:** the same page shows the key and says to open tarndesk.com/download on the Mac. The key is pasted once.
- **Another Mac:** download Tarn there, open it, choose “I already bought it” and paste the key. A 1-Mac key has to be removed from the old Mac first (Settings → License → Remove); a 3-Mac key goes on each Mac. The key is in the purchase email, and Settings → License on a Mac that has it has a Copy button (Universal Clipboard takes it to a Mac nearby on the same Apple Account). Nobody types it. Dodo's email can't carry a one-click link with the key in it: the entitlement's activation message is fixed text.
- **No Macs left:** activation answers 422, `LICENSE_KEY_LIMIT_REACHED`. Tarn says the key is in use on another Mac, to Remove it there (Settings → License), and to write in if they can't get to that Mac. It names no number: the server doesn't say which tier a refused key is. There is no other way for the buyer to free one (below).
- The website only sells. The footer has the two links a buyer may need later: `/download`, and `/key`, Dodo's customer portal, where the email address they paid with gets them their key and invoice.
- `/thanks` and `/unlock` are both `website/thanks.html`. It takes the key out of the address bar and keeps it in that browser, so the page still works later. The key also arrives by email.
- Any website can open a `tarn://` link, so Tarn uses one only to try a key on a Mac that has none.

## The server

Keys are sold and checked by Dodo Payments, through public endpoints that need no secret: `licenses/activate`, `licenses/validate` and `licenses/deactivate`.

- Tarn sends the key and the kind of Mac ("MacBook Air · M5"). Never the Mac's own name, and nothing about chats or files.
- Any seller's key activates on the shared server, so Tarn checks that the product is one of its two and gives the activation back if not. The answer to `activate` carries the product id (not the activations used or allowed); `validate` only says `valid`.
- A key is checked once a week while the Mac is online. Being offline never counts against it. A key is dropped only after two "no" answers a day apart, so a fault on the server locks nobody out.

The server, the products and the first day of the sale are build settings in `project.yml` (`TARN_LICENSE_SERVER`, `TARN_LICENSE_PRODUCT`, `TARN_LICENSE_PRODUCT_3_MACS`, `TARN_PAID_SINCE`). Debug builds use Dodo's test server and test products. A product left empty isn't sold yet: its keys are refused like anyone else's, and the rest works.

`/buy` and `/buy/app` in `website/vercel.json` point at the live `tarn` product, `/buy/3-macs` at the live `tarn (3 Macs)` product, and `/key` at Dodo's customer portal. A product's live id is in two places: under Release in `project.yml` and in `website/vercel.json` (its test-mode id is under Debug). Don't deploy the website before Dodo has approved the account, or a Buy button opens an error page. `scripts/release.sh` stops if a product or the date is missing, or if the website doesn't sell those same two live products. `scripts/publish.sh` stops while any live checkout doesn't open.

### On Dodo

Each product has its own License Key entitlement (Entitlements → +): automatic fulfillment, no expiration, activations limit 1 for `tarn` and 3 for `tarn (3 Macs)`. The same two in test mode and in live mode.

### Freeing an activation

From Dodo's docs (features/customer-portal, features/license-keys and the API reference, read 23 December 2026):

- **The buyer can't, outside Tarn.** The customer portal (`/key`) shows the keys tied to their purchases, with invoices and payments, but has no control to remove an activation. Remove in Tarn's Settings → License, on the Mac that has the key, is the only way, so the no-Macs-left message doesn't send people to the portal.
- **The seller can, through the API.** The docs describe no dashboard control for one activation (Sales → License Keys is a list for audit and search). With the secret API key, outside the app: `GET /license_key_instances?license_key_id=…` lists a key's activations, and the public `POST /licenses/deactivate` with the key and an `lki_` id frees one. `PATCH /license_keys/{id}` can also raise one key's `activations_limit` (marked deprecated in the reference).

## Testing

`LicenseTests.swift` covers the rules and the key against scripted answers. `-TarnLicenseFlow <key>` (Debug) walks the app through no key, a wrong key, the key and Remove; `-TarnLicenseServer`, `-TarnLicenseProduct` and `-TarnLicenseProduct3Macs` point it at a stand-in server.
