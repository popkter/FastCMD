import type { Commands } from './commands';
import type { LauncherState } from './types';
import { defaultConfig, persist, stored } from './previewFixtures';
import { emitPreview } from './previewEvents';

const cards = new Map<string,Window>();
let expanded = true, pinned = false;
const config = () => stored('config',defaultConfig);
const changed = () => emitPreview({type:'launcher_state_changed'});
function state(): LauncherState {
  for (const [id,card] of cards) if (card.closed) cards.delete(id);
  const launcher = config().floating_launcher;
  return {visible:launcher.enabled,style:launcher.style,expanded,pinned,open_cards:[...cards.keys()],returning_cards:[],foreground:null};
}
async function openCard({toolId}: {toolId:string}) {
  const existing = cards.get(toolId);
  if (existing && !existing.closed) { existing.focus(); return; }
  const win = window.open('?mode=card&toolId='+encodeURIComponent(toolId),'_blank');
  if (!win) throw new Error('Allow pop-up windows to open a script card.');
  win.opener = null; cards.set(toolId,win); changed();
}
async function closeCard({toolId}: {toolId:string}) {
  const win = cards.get(toolId);
  if (win) { win.close(); cards.delete(toolId); }
  else if (new URLSearchParams(location.search).get('toolId') === toolId) window.close();
  changed();
}
window.addEventListener('storage',e => { if (e.key === 'pt.preview.config') changed(); });
export const previewLauncher: Partial<Commands> = {
  launcher_get_state: async () => state(),
  launcher_set_style: async ({style}) => { const next=config(); next.floating_launcher.style=style; persist('config',next); changed(); },
  launcher_set_visible: async ({visible}) => { const next=config(); next.floating_launcher.enabled=visible; persist('config',next); changed(); },
  launcher_set_expanded: async args => { expanded=args.expanded; changed(); },
  launcher_set_pinned: async args => { pinned=args.pinned; changed(); },
  open_tool_card_window:openCard, launcher_open_card:openCard, launcher_close_card:closeCard, launcher_return_card:closeCard,
};
