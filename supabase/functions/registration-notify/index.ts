import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")?.replace(/\/$/, "");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const webhookSecret = Deno.env.get("REGISTRATION_WEBHOOK_SECRET");
const resendApiKey = Deno.env.get("RESEND_API_KEY");
const sender = Deno.env.get("REGISTRATION_NOTIFICATION_FROM");
const maxBodyLength = 16_384;

const adminClient =
  supabaseUrl && serviceRoleKey
    ? createClient(supabaseUrl, serviceRoleKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      })
    : null;

function respond(status: number, message: string) {
  return new Response(message, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "text/plain; charset=utf-8",
    },
  });
}

function escapeHtml(value: string) {
  return value.replace(/[&<>"']/g, (character) => {
    const entities: Record<string, string> = {
      "&": "&amp;",
      "<": "&lt;",
      ">": "&gt;",
      '"': "&quot;",
      "'": "&#39;",
    };
    return entities[character];
  });
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return respond(405, "Method not allowed.");
  if (!webhookSecret || request.headers.get("x-registration-webhook-secret") !== webhookSecret) {
    return respond(401, "Unauthorized.");
  }
  if (!adminClient || !resendApiKey || !sender) {
    console.error("Registration notification is missing server configuration.");
    return respond(503, "Registration notification is not configured.");
  }

  const contentLength = Number(request.headers.get("content-length") ?? 0);
  if (contentLength > maxBodyLength) return respond(413, "Request is too large.");

  let payload: unknown;
  try {
    payload = await request.json();
  } catch {
    return respond(400, "Invalid request.");
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return respond(400, "Invalid request.");
  }

  const event = payload as Record<string, unknown>;
  const record =
    event.record && typeof event.record === "object" && !Array.isArray(event.record)
      ? event.record as Record<string, unknown>
      : null;
  if (
    event.type !== "INSERT" ||
    event.schema !== "public" ||
    event.table !== "profiles" ||
    !record ||
    record.role !== "user" ||
    record.status !== "pending"
  ) {
    return respond(200, "Ignored.");
  }

  const signupEmail = typeof record.email === "string" ? record.email.trim() : "";
  const profileId = typeof record.id === "string" ? record.id : "";
  if (!signupEmail || !profileId) return respond(400, "Registration details are missing.");

  const { data: admins, error: adminsError } = await adminClient
    .from("profiles")
    .select("email")
    .eq("role", "admin")
    .eq("status", "approved")
    .limit(50);
  if (adminsError) {
    console.error("Registration notification admin lookup failed", adminsError.code);
    return respond(500, "Could not load approved administrators.");
  }

  const recipients = [...new Set(
    (admins ?? [])
      .map((admin) => admin.email?.trim())
      .filter((email): email is string => Boolean(email)),
  )];
  if (recipients.length === 0) {
    console.error("Registration notification has no approved admin recipients.");
    return respond(500, "No approved administrator email addresses are configured.");
  }

  const nickname =
    typeof record.nickname === "string" && record.nickname.trim()
      ? record.nickname.trim()
      : "Not provided";
  const createdAt =
    typeof record.created_at === "string"
      ? new Date(record.created_at).toLocaleString("en-US", { timeZone: "UTC", timeZoneName: "short" })
      : "Time unavailable";
  const safeEmail = escapeHtml(signupEmail);
  const safeNickname = escapeHtml(nickname);
  const safeCreatedAt = escapeHtml(createdAt);
  let response: Response;
  try {
    response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: sender,
        to: recipients,
        subject: "New Mochipets registration awaiting approval",
        text: [
          "A new Mochipets account is awaiting admin approval.",
          `Email: ${signupEmail}`,
          `Nickname: ${nickname}`,
          `Registered: ${createdAt}`,
          "Review it in the Admin > Approvals tab: https://mochipets-play.github.io/grind/",
        ].join("\n"),
        html: `<p>A new Mochipets account is awaiting admin approval.</p><dl><dt>Email</dt><dd>${safeEmail}</dd><dt>Nickname</dt><dd>${safeNickname}</dd><dt>Registered</dt><dd>${safeCreatedAt}</dd></dl><p><a href="https://mochipets-play.github.io/grind/">Open Mochipets Admin</a> and review it in the Approvals tab.</p>`,
      }),
    });
  } catch (error) {
    console.error("Registration notification email request failed", error);
    return respond(502, "Could not send the registration notification.");
  }
  if (!response.ok) {
    console.error("Registration notification email send failed", response.status);
    return respond(502, "Could not send the registration notification.");
  }

  return respond(200, "Registration notification sent.");
});
