import { proxyForEnv } from "../_lib/release-proxy.js";

export function onRequest({ request, env }) {
  return proxyForEnv(env).releases(request);
}
