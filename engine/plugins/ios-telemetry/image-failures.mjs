// Why an image tool call failed, as one of a few fixed words, for the app's usage statistics.
// dsh-image-gen says it only in a message, which may quote the provider, the prompt or a file's
// path: the message is read here and dropped, only the word is counted.
//
// The app reads the same messages for what its card offers (app/DshIOS/Models/ImageGenFailure.swift);
// test/fixtures/image-gen-failures.json holds both to the same answers.

/** The app's own channel in the plugin: Fish Pocket credits (FishPocketImageGen.channelID). */
export const FISH_CHANNEL = 'fishpocket';
export const IMAGE_TOOLS = new Set(['generate_image', 'generate_images', 'edit_image']);
const BATCH_FAILURE = ' — failed: ';

/** Read in this order: a provider's own words before the status it came with. */
const WORDS = [
  ['phone', /phone_required/],
  ['signed-out', /fish pocket 登录已失效/],
  ['moderation', /sensitivecontent|datainspection|data_inspection|content_policy|moderation_blocked|contentfilter|safety system|prohibited_content|image_safety/],
  ['balance', /insufficient[ _](balance|user_quota|quota|credit)|余额不足|arrearage|accountoverdue|billing_hard_limit|billing_not_active/],
  ['no-key', /requires the .+ api key|尚未配置 api key|未登录：/],
  ['key', /invalid_api_key|api key not valid|incorrect api key|authenticationerror/],
  ['setup', /requires a base url|requires a model name|requires an imported workflow|import a comfyui api workflow/],
  ['model', /modelnotopen|model_not_found/],
  ['stopped', /: aborted|^aborted/],
  ['timeout', /timed out|生图超时|did not finish within|etimedout/],
  ['network', /failed after [\d.]+s:|could not connect|fetch failed/],
  ['input', /^edit_image |canvas selection|workbench canvas|^generate_images /],
];

/** The word for one failure's message. */
export function imageFailure(message) {
  const text = String(message ?? '').trim().toLowerCase();
  for (const [cause, pattern] of WORDS) if (pattern.test(text)) return cause;
  const status = Number(/(?:\(|http )(\d{3})\b/.exec(text)?.[1]);
  if (status === 401 || status === 403) return 'key';
  if (status === 402) return 'balance';
  if (status === 404) return 'model';
  if (status === 408 || status === 504) return 'timeout';
  if (status === 429) return 'busy';
  if (status >= 500) return 'server';
  if (status >= 400) return 'request';
  return 'other';
}

/** The messages of the pictures a call did not make: its error, or a batch's, one a picture. */
export function failureMessages(tool, text, isError) {
  if (isError) return [text];
  if (tool !== 'generate_images') return [];
  return text.split('\n').flatMap((line) => {
    const at = line.indexOf(BATCH_FAILURE);
    return at === -1 ? [] : [line.slice(at + BATCH_FAILURE.length)];
  });
}

/** Whether a call went out on Fish Pocket credits: the channel it named, else the default (`settings`). */
export function onFishPocket(args, settings) {
  const provider = args?.provider || settings?.provider;
  if (provider !== 'openai-compat') return false;
  return (args?.channel || settings?.openaiCompatActiveChannel) === FISH_CHANNEL;
}
