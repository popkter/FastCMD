import { proxyForEnv } from "../../_lib/release-proxy.js";

export function onRequest({ request, env, params }) {
  return proxyForEnv(env).download(request, params.asset);
}
