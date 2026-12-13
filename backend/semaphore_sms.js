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

function normalizePhilippineMobileNumber(value) {
  if (typeof value !== 'string') return null;

  let digits = value.replace(/\D/g, '');
  if (digits.startsWith('63')) {
    digits = digits.slice(2);
  } else if (digits.startsWith('0')) {
    digits = digits.slice(1);
  }
  return /^9\d{9}$/.test(digits) ? `63${digits}` : null;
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
  const results = [];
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

    const batchResults = result.map((responseItem, index) => {
      const item = responseItem && typeof responseItem === 'object'
        ? responseItem
        : {};
      const status = typeof item.status === 'string'
        ? item.status.trim().toLowerCase()
        : '';
      const accepted = ACCEPTED_STATUSES.has(status) || item.message_id != null;
      const cost = item.cost == null || item.cost === ''
        ? null
        : Number(item.cost);
      const messageCount = item.message_count == null || item.message_count === ''
        ? null
        : Number(item.message_count);
      return {
        accepted,
        senderName: typeof item.sender_name === 'string' && item.sender_name.trim()
          ? item.sender_name.trim()
          : config.senderName || null,
        recipient: typeof item.recipient === 'string' && item.recipient.trim()
          ? item.recipient.trim()
          : batch[index],
        message: typeof item.message === 'string' ? item.message : message,
        cost: Number.isFinite(cost) ? cost : null,
        messageLength: Array.from(message).length,
        smsLength: Number.isInteger(messageCount) && messageCount >= 0
          ? messageCount
          : null,
        source: typeof item.source === 'string' && item.source.trim()
          ? item.source.trim()
          : null,
        type: typeof item.type === 'string' && item.type.trim()
          ? item.type.trim()
          : null,
        status: typeof item.status === 'string' && item.status.trim()
          ? item.status.trim()
          : accepted ? 'accepted' : 'failed',
      };
    });
    const acceptedInBatch = batchResults.filter((item) => item.accepted).length;
    if (acceptedInBatch < batch.length) {
      console.error(
        `Semaphore did not accept ${batch.length - acceptedInBatch} message(s) in a batch`,
      );
    }
    acceptedCount += acceptedInBatch;
    results.push(...batchResults);
  }

  return { acceptedCount, results };
}

module.exports = {
  SemaphoreApiError,
  getSemaphoreConfig,
  normalizePhilippineMobileNumber,
  sendSemaphoreSms,
};
