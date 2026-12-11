import { toNextJsHandler } from "better-auth/next-js";
import { auth, createAuth } from "@/lib/auth/config";

const handler = auth && toNextJsHandler(auth);

export async function GET(request: Request) {
  if (handler) {
    switch (new URL(request.url).pathname) {
      case "/api/auth/providers":
        return handler.GET(request);
      case "/api/auth/callback/google": {
        // Keep Better Auth's temporary OAuth user, account and tokens scoped to this one callback.
        // Both the OAuth state and the resulting session travel in cookies across instances.
        const callback = createAuth(process.env);
        if (callback) return toNextJsHandler(callback).GET(request);
      }
    }
  }
  return new Response(null, { status: 404 });
}

export async function POST(request: Request) {
  if (handler) {
    switch (new URL(request.url).pathname) {
      case "/api/auth/sign-in/social":
      case "/api/auth/sign-in/preview":
      case "/api/auth/sign-out":
        return handler.POST(request);
    }
  }
  return new Response(null, { status: 404 });
}
