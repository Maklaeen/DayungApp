const SEMAPHORE_MESSAGES_URL = 'https://api.semaphore.co/api/v4/messages';
const MAX_RECIPIENTS_PER_REQUEST = 1000;
const ACCEPTED_STATUSES = new Set(['queued', 'pending', 'sent']);

class SemaphoreApiError extends Error {
  constructor(message) {
    super(message);
    this.name = 'SemaphoreApiError';
  }
}

function getSemaphoreConfig(env = process.env) {
  const apiKey = typeof env.SEMAPHORE_API_KEY === 'string'
    ? env.SEMAPHORE_API_KEY.trim()
    : '';
  const senderName = typeof env.SEMAPHORE_SENDER_NAME === 'string'
    ? env.SEMAPHORE_SENDER_NAME.trim()
    : '';

  if (!apiKey) return null;
  return { apiKey, senderName };
}

async function sendSemaphoreSms({
  config,
  numbers,
  message,
  fetchImpl = globalThis.fetch,
}) {
  if (!config) {
    throw new SemaphoreApiError('Semaphore is not configured.');
  }

  let acceptedCount = 0;
  for (let start = 0; start < numbers.length; start += MAX_RECIPIENTS_PER_REQUEST) {
    const batch = numbers
      .slice(start, start + MAX_RECIPIENTS_PER_REQUEST)
      .filter((number) => typeof number === 'string' && number.trim().length > 0);
    if (batch.length === 0) continue;

    const form = new URLSearchParams({
      apikey: config.apiKey,
      number: batch.join(','),
      message,
    });
    if (config.senderName) form.set('sendername', config.senderName);

    const response = await fetchImpl(SEMAPHORE_MESSAGES_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: form,
    });
    const responseBody = await response.text();
    let result;
    try {
      result = JSON.parse(responseBody);
    } catch {
      throw new SemaphoreApiError(
        `Semaphore returned an invalid response (HTTP ${response.status}).`,
      );
    }

    if (!response.ok) {
      throw new SemaphoreApiError(
        `Semaphore rejected the request (HTTP ${response.status}).`,
      );
    }
    if (!Array.isArray(result) || result.length !== batch.length) {
      throw new SemaphoreApiError('Semaphore returned an unexpected message count.');
    }

    const acceptedInBatch = result.filter((item) => {
      if (!item || typeof item !== 'object') return false;
      const status = typeof item.status === 'string'
        ? item.status.toLowerCase()
        : '';
      return ACCEPTED_STATUSES.has(status) || item.message_id != null;
    }).length;
    if (acceptedInBatch < batch.length) {
      console.error(
        `Semaphore did not accept ${batch.length - acceptedInBatch} message(s) in a batch`,
      );
    }
    acceptedCount += acceptedInBatch;
  }

  return acceptedCount;
}

module.exports = {
  SemaphoreApiError,
  getSemaphoreConfig,
  sendSemaphoreSms,
};
