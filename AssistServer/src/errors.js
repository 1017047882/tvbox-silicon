'use strict';
// 统一错误分类：客户端依据 code 与 retryable 决定提示与重试策略（方案 4.2）。

class AssistError extends Error {
  constructor(code, message, retryable, status) {
    super(message);
    this.code = code;
    this.retryable = retryable;
    this.status = status || 502;
  }
}

const ERR = {
  upstream: (msg) => new AssistError('upstream', msg || '上游源站请求失败', true, 504),
  timeout: (msg) => new AssistError('timeout', msg || '上游源站超时', true, 504),
  parse: (msg) => new AssistError('parse', msg || '上游返回结构无法解析', false, 502),
  notFound: (msg) => new AssistError('not_found', msg || '资源或源不存在', false, 404),
  badRequest: (msg) => new AssistError('bad_request', msg || '请求参数不合法', false, 400),
  fetchSubscribe: (msg) => new AssistError('subscribe_fetch', msg || '订阅地址拉取失败', true, 502),
  subscribeParse: (msg) => new AssistError('subscribe_parse', msg || '订阅内容无法解析', false, 400),
};

// 简单响应封装：出错统一为 { error: { code, message, retryable } }
function sendError(res, err) {
  const e = err instanceof AssistError ? err : new AssistError('internal', '服务内部错误', false, 500);
  res.status(e.status).json({ error: { code: e.code, message: e.message, retryable: e.retryable } });
}

module.exports = { AssistError, ERR, sendError };
