import { proxyForEnv } from "../../../_lib/release-proxy.js";

export function onRequest({ request, env, params }) {
  return proxyForEnv(env).downloadTag(request, params.tag, params.asset);
}
