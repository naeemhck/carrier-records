# Karvaan organization handover

## Configure the business

1. Confirm the legal company name and billing details with the owner. Enter them in Company / کمپنی.
2. Create the two approved offices in Offices, vehicles and people / دفاتر، گاڑیاں اور لوگ. Assign staff to the offices they actually work in.
3. Add customers, owners, brokers and drivers with their existing party roles. Add vehicle registrations with the correct owner and optional default driver. Add routes and expense categories approved by the business.
4. Have the administrator create the five named staff accounts and confirm each account's office access. Check that a staff member cannot view or post another office's records without permission.
5. Have the owner check the master records and company details before using them to issue documents.

Only administrators can create or edit expense categories. Staff select existing categories when adding expenses. QA can reuse the five names in [the preview category fixture](../tools/karvaan/qa-expense-categories.json) once the owner authorizes the QA data change. Create them through the existing administrator `save_master_record` command with kind `CATEGORY`. Get the generated codes from Excel imports before preparing expense rows.

## Import records

Open Excel imports / درآمد and download the current template from the application. Use the application's template for the release being tested. Fill the approved master records first. Follow [Import setup](imports-setup.md) for sheet names, row keys, duplicate handling and date formats. Review the validation report and correct errors before confirming the batch. Reopen the imported records and reconcile their counts to the accepted rows.

## Staff quick start

- **New trip / نیا دورہ:** Choose the two offices and vehicle. Add the customer, car count and agreed total fare. Review the trip and save the draft. Dispatch when the vehicle leaves.
- **Take money / پیسے لیں:** Pick the payer and recipient. Select the trip and the amount to apply. Check the balance on the review screen before confirming.
- **Give money / پیسے دیں:** Pick who paid and who received it. Select the trip and the available funds. Confirm only after checking the amount and recipient.
- **Add expense / خرچ شامل کریں:** Pick the category and vehicle. Enter the amount, who paid and who bears the cost. Add a receipt if available.
- **Documents / دستاویزات:** Choose **Create document**. Select the recipient and trip for a customer invoice, or select a customer, owner or broker and an eligible actual payment for a receipt. Preview the record, verify the details, then select **Issue document** and confirm. The numbered record appears in **Issued documents**.

Only customer invoices and payment receipts for an external recipient can be issued. Staff and administrators can issue them when they have server-authorized access to the records and an eligible recording office. Both preview and issuance require an administrator to have saved Company setup, a nonblank company name, and a nonblank display name for the signed-in issuer. When setup is incomplete, staff should ask an administrator to save Company details and check their display name, then preview again. Administrators can open Company directly from the setup message.

Vehicle monthly, Customer statement, the other reports and internal receipt previews offer export and print. **Save / share PDF**, **Save / share Excel** and **Print** use the preview without filing a numbered document. After confirming issuance, return to **Documents** to find the saved invoice or receipt by its number or recipient.

**Create linked return / منسلک واپسی کا سفر بنائیں** appears in Trip details for a non-cancelled trip when you can record trips at its destination office. The return starts at that office and uses the same vehicle. An Arrived trip is eligible. Staff assigned only to Karachi can open the outbound Karachi-to-Islamabad trip, then ask the Islamabad office to create its linked return. Cancelled trips cannot be linked as the outbound trip.

## Pilot and release evidence

Use a named synthetic QA account and TEST records. Record the deployed commit, role, office, each record ID, and the expected and observed results. Exercise a draft through its trip lifecycle, both payment directions, trip expenses, reports and invoice language modes, documents, imports and backups. Reopen each saved record after a fresh sign-in. Reconcile outstanding amounts, cash held, amounts due and expenses across Home, Money, Expenses and Reports using the same office and dates. Include any records excluded because they are historical. Rehearse restore into a separate test database following [Backup setup](backups-setup.md) and capture the backup identity, restore checks and elapsed time. Ask a staff member to repeat the main tasks unaided using [the Windows pilot checklist](windows-pilot-checklist.md).

## Production configuration and rollback

Supply `APP_ENV`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` and `APP_BUSINESS_ID` through the existing local define mechanism described in [Web deployment](web-deployment.md). Confirm the production business ID, owner-approved admin email and target hostname. Check the target before deploying, and verify production contains only owner-approved records and staff accounts. Retain the last known good build, its deployment ID and current backup verification evidence.

Publish only after the owner approves the exact artifact and target. If a release fails, stop new posting and restore service using the previous verified application deployment. Keep the current database intact while investigating. A database restore requires its own recovery decision, a verified backup and the restore checklist.

## Support

For an issue, note the screen, time, office, role, record number, and what the user expected. Exclude personal data and credentials from screenshots. If a confirmation is ambiguous, check the register and follow the application's retry path. Avoid creating a second payment or document for the same event.
