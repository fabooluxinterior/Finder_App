# SMS sign-in (India): DLT and MSG91 checklist

Real SMS codes only reach phones in India when the sender and the message text are **DLT-registered**. Without this,
operators silently drop the text, whatever the code does. Test numbers (fixed codes in Supabase) work without it.

## Owner checklist
1. In MSG91, start DLT registration (assisted registration is offered). Register the business (principal entity) and note the **principal entity ID**.
2. Register a 6-letter **header** (sender name) and an **OTP content template**, for example
   `Your Vouby verification code is {#var#}. Do not share it with anyone.` Approval usually takes 1 to 3 working days.
3. In MSG91 create an **OTP template linked to the DLT template ID**. Note the MSG91 **template ID** and the **auth key**.
4. Give the three secrets to the project (Supabase function secrets, never Git): `MSG91_AUTHKEY`, `MSG91_TEMPLATE_ID`, `SEND_SMS_HOOK_SECRET`.
5. Deploy the `send-sms` function, then enable it in Supabase: Authentication, Hooks, Send SMS.
6. Remove the test numbers before launch.

Until DLT is approved, sign in with the test numbers or switch the app to email codes.

## Reading failures
`send-sms` logs one line per attempt: the number masked to its last 4 digits, the result and a plain reason such as
"DLT template is not approved or not linked to the MSG91 template", "MSG91 auth key is wrong or missing" or
"MSG91 balance is too low". The code, the key and the full number are never logged.
