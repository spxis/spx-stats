import { createAuthClient } from "better-auth/client";
import { setHint } from "./hint";

export const authClient = createAuthClient();

export async function signOut() {
  try {
    const { error } = await authClient.signOut();
    if (error) return;
    setHint(false);
    // A full load discards the old account state and reads the cleared cookies.
    // eslint-disable-next-line @next/next/no-location-assign-relative-destination
    location.assign("/");
  } catch { /* keep the signed-in menu so the reader can retry */ }
}
