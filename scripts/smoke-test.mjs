#!/usr/bin/env node
// QChat 煙霧測試腳本
// 用途：驗證 Milestone 0 部署後的關鍵路徑
// 執行：npm run smoke（需先 wrangler dev --local 或部署到 production）

import { fetch } from 'undici';

const BASE_URL = process.env.QCHAT_BASE_URL || 'http://localhost:8787';
const API_KEY = process.env.MCP_API_KEY || 'local-dev-key-change-me-in-production';

const headers = {
  'Content-Type': 'application/json',
  'Authorization': `Bearer ${API_KEY}`,
};

async function request(method, path, body) {
  const res = await fetch(`${BASE_URL}${path}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json;
  try { json = JSON.parse(text); } catch { json = text; }
  return { status: res.status, data: json };
}

async function run() {
  console.log('🔥 QChat 煙霧測試開始');
  console.log(`Base URL: ${BASE_URL}`);
  console.log('');

  let passed = 0;
  let failed = 0;

  function check(name, condition, detail = '') {
    if (condition) {
      console.log(`  ✅ ${name}`);
      passed++;
    } else {
      console.log(`  ❌ ${name}${detail ? ' - ' + detail : ''}`);
      failed++;
    }
  }

  // 1. 健康檢查
  const health = await request('GET', '/health');
  check('GET /health 回 200', health.status === 200, `status=${health.status}`);
  check('health 含 version', health.data?.version !== undefined);

  // 2. MCP tools/list
  const toolsList = await request('POST', '/mcp', {
    jsonrpc: '2.0',
    id: 1,
    method: 'tools/list',
    params: {},
  });
  check('POST /mcp tools/list 回 200', toolsList.status === 200, `status=${toolsList.status}`);
  const toolNames = toolsList.data?.result?.tools?.map(t => t.name) || [];
  check('含 get_context', toolNames.includes('get_context'));
  check('含 export_data', toolNames.includes('export_data'));
  check('含 propose_transactions', toolNames.includes('propose_transactions'));
  check('含 confirm_proposal', toolNames.includes('confirm_proposal'));

  // 3. get_context
  const ctx = await request('POST', '/mcp', {
    jsonrpc: '2.0',
    id: 2,
    method: 'tools/call',
    params: { name: 'get_context', arguments: {} },
  });
  check('get_context 回 200', ctx.status === 200);
  check('get_context 含 today', ctx.data?.result?.content?.[0]?.text?.includes('today') ?? false);
  check('get_context 含 timezone Asia/Taipei', ctx.data?.result?.content?.[0]?.text?.includes('Asia/Taipei') ?? false);
  check('get_context 含 accounts 陣列', Array.isArray(ctx.data?.result?.content?.[0]?.text ? JSON.parse(ctx.data.result.content[0].text).accounts : null));

  // 4. propose_transactions（簡單收入測試）
  const propose = await request('POST', '/mcp', {
    jsonrpc: '2.0',
    id: 3,
    method: 'tools/call',
    params: {
      name: 'propose_transactions',
      arguments: {
        transactions: [
          {
            kind: 'income',
            occurred_on: new Date().toISOString().slice(0, 10),
            posted_on: new Date().toISOString().slice(0, 10),
            total_minor: 6000000, // 60,000 TWD
            currency: 'TWD',
            description: '薪資',
            note: '煙霧測試收入',
            splits: [{ category: '薪資', amount_minor: 6000000 }],
            tenders: [{ funding_account: '銀行帳戶', amount_minor: 6000000 }],
          },
        ],
      },
    },
  });
  check('propose_transactions 回 200', propose.status === 200);
  const proposalId = propose.data?.result?.content?.[0]?.text
    ? JSON.parse(propose.data.result.content[0].text).proposal_id
    : null;
  check('propose 回傳 proposal_id', !!proposalId);

  // 5. confirm_proposal
  if (proposalId) {
    const confirm = await request('POST', '/mcp', {
      jsonrpc: '2.0',
      id: 4,
      method: 'tools/call',
      params: {
        name: 'confirm_proposal',
        arguments: { proposal_id: proposalId },
      },
    });
    check('confirm_proposal 回 200', confirm.status === 200);
    check('confirm 回傳交易 ID', confirm.data?.result?.content?.[0]?.text?.includes('transaction_id') ?? false);
  }

  // 6. 查詢驗證
  const search = await request('POST', '/mcp', {
    jsonrpc: '2.0',
    id: 5,
    method: 'tools/call',
    params: {
      name: 'query_ledger',
      arguments: { action: 'search_transactions', query: { limit: 5 } },
    },
  });
  check('query_ledger search_transactions 回 200', search.status === 200);

  console.log('');
  console.log(`結果：${passed} 通過 / ${failed} 失敗`);
  process.exit(failed > 0 ? 1 : 0);
}

run().catch(err => {
  console.error('測試執行錯誤:', err);
  process.exit(1);
});
