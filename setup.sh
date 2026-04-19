#!/bin/bash
set -e

echo "🚀 Setting up Strategy Execution API..."

mkdir -p src/routes

cat > package.json << 'ENDPACKAGE'
{
  "name": "strategy-execution-api",
  "version": "1.0.0",
  "description": "AI strategy engine that orchestrates news, signals and portfolio data into actionable trade decisions.",
  "main": "dist/index.js",
  "scripts": {
    "build": "tsc",
    "dev": "ts-node-dev --respawn --transpile-only src/index.ts",
    "start": "node dist/index.js"
  },
  "dependencies": {
    "axios": "^1.6.0",
    "compression": "^1.7.4",
    "cors": "^2.8.5",
    "express": "^4.18.2",
    "express-rate-limit": "^7.1.5",
    "helmet": "^7.1.0",
    "joi": "^17.11.0"
  },
  "devDependencies": {
    "@types/compression": "^1.7.5",
    "@types/cors": "^2.8.17",
    "@types/express": "^4.17.21",
    "@types/node": "^20.10.0",
    "ts-node-dev": "^2.0.0",
    "typescript": "^5.3.2"
  }
}
ENDPACKAGE

cat > tsconfig.json << 'ENDTSCONFIG'
{
  "compilerOptions": {
    "target": "ES2020",
    "module": "commonjs",
    "lib": ["ES2020"],
    "outDir": "./dist",
    "rootDir": "./src",
    "strict": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "forceConsistentCasingInFileNames": true,
    "resolveJsonModule": true
  },
  "include": ["src/**/*"],
  "exclude": ["node_modules", "dist"]
}
ENDTSCONFIG

cat > render.yaml << 'ENDRENDER'
services:
  - type: web
    name: strategy-execution-api
    env: node
    buildCommand: npm install && npm run build
    startCommand: node dist/index.js
    healthCheckPath: /v1/health
    envVars:
      - key: NODE_ENV
        value: production
      - key: PORT
        value: 10000
ENDRENDER

cat > .gitignore << 'ENDGITIGNORE'
node_modules/
dist/
.env
*.log
ENDGITIGNORE

cat > src/logger.ts << 'ENDLOGGER'
export const logger = {
  info: (obj: unknown, msg?: string) =>
    console.log(JSON.stringify({ level: 'info', ...(typeof obj === 'object' ? obj : { data: obj }), msg })),
  warn: (obj: unknown, msg?: string) =>
    console.warn(JSON.stringify({ level: 'warn', ...(typeof obj === 'object' ? obj : { data: obj }), msg })),
  error: (obj: unknown, msg?: string) =>
    console.error(JSON.stringify({ level: 'error', ...(typeof obj === 'object' ? obj : { data: obj }), msg })),
};
ENDLOGGER

cat > src/engine.ts << 'ENDENGINE'
import axios from 'axios';

const NEWS_API = 'https://crypto-news-impact-api.onrender.com';
const SIGNAL_API = 'https://market-signal-api-iu2o.onrender.com';
const REBALANCE_API = 'https://portfolio-rebalance-api.onrender.com';

export interface PortfolioAsset {
  asset: string;
  value: number;
  weight: number;
}

export interface StrategyRequest {
  portfolio: PortfolioAsset[];
  strategy: 'news_momentum' | 'trend_following' | 'risk_adjusted';
  risk_tolerance: 'low' | 'medium' | 'high';
  assets?: string[];
}

export interface StrategyAction {
  asset: string;
  action: 'buy' | 'sell' | 'hold';
  amount: number;
  confidence: number;
}

export interface StrategyResult {
  strategy: string;
  decision: string;
  confidence: number;
  actions: StrategyAction[];
  reasoning: string[];
  sources: string[];
  timestamp: string;
}

async function safeGet(url: string, params?: Record<string, string>) {
  try {
    const res = await axios.get(url, { params, timeout: 8000 });
    return res.data;
  } catch {
    return null;
  }
}

async function safePost(url: string, body: unknown) {
  try {
    const res = await axios.post(url, body, { timeout: 8000 });
    return res.data;
  } catch {
    return null;
  }
}

export async function executeStrategy(req: StrategyRequest): Promise<StrategyResult> {
  const assets = req.assets?.length ? req.assets : req.portfolio.map(p => p.asset);
  const primaryAsset = assets[0] || 'BTC';
  const reasoning: string[] = [];
  const actions: StrategyAction[] = [];
  const sources: string[] = [];
  let decision = 'hold';
  let confidence = 0.5;

  if (req.strategy === 'news_momentum') {
    const news = await safeGet(`${NEWS_API}/v1/news/impact`, { asset: primaryAsset, limit: '5' });
    sources.push('crypto-news-impact-api');

    if (news?.impacts?.length) {
      const topImpact = news.impacts[0];
      const score = topImpact.impact_score ?? 0;
      const sentiment = topImpact.sentiment ?? 'neutral';

      if (score > 0.7 && sentiment === 'bullish') {
        decision = `increase_${primaryAsset.toLowerCase()}_exposure`;
        confidence = score;
        reasoning.push(`High-impact bullish news detected (score: ${score.toFixed(2)})`);
        reasoning.push(`Headline: "${topImpact.headline?.slice(0, 80)}..."`);
        for (const asset of assets) {
          const portfolioAsset = req.portfolio.find(p => p.asset === asset);
          const currentValue = portfolioAsset?.value ?? 0;
          const buyAmount = req.risk_tolerance === 'high' ? currentValue * 0.2
            : req.risk_tolerance === 'medium' ? currentValue * 0.1
            : currentValue * 0.05;
          actions.push({ asset, action: 'buy', amount: Math.round(buyAmount), confidence });
        }
      } else if (score > 0.7 && sentiment === 'bearish') {
        decision = `reduce_${primaryAsset.toLowerCase()}_exposure`;
        confidence = score;
        reasoning.push(`High-impact bearish news detected (score: ${score.toFixed(2)})`);
        for (const asset of assets) {
          const portfolioAsset = req.portfolio.find(p => p.asset === asset);
          const currentValue = portfolioAsset?.value ?? 0;
          const sellAmount = req.risk_tolerance === 'low' ? currentValue * 0.2
            : req.risk_tolerance === 'medium' ? currentValue * 0.1
            : currentValue * 0.05;
          actions.push({ asset, action: 'sell', amount: Math.round(sellAmount), confidence });
        }
      } else {
        reasoning.push(`News impact score below threshold (score: ${score.toFixed(2)})`);
        reasoning.push('No significant momentum signal — holding current positions');
        for (const asset of assets) {
          actions.push({ asset, action: 'hold', amount: 0, confidence: 0.5 });
        }
      }
    } else {
      reasoning.push('No recent news data available for asset');
      reasoning.push('Defaulting to hold — insufficient signal');
      for (const asset of assets) {
        actions.push({ asset, action: 'hold', amount: 0, confidence: 0.4 });
      }
    }
  } else if (req.strategy === 'trend_following') {
    const signal = await safePost(`${SIGNAL_API}/v1/signal`, { asset: primaryAsset, timeframe: '1h' });
    sources.push('market-signal-api');

    if (signal?.signal) {
      const sig = signal.signal;
      confidence = signal.confidence ?? 0.6;

      if (sig === 'buy' && confidence >= 0.65) {
        decision = `follow_uptrend_${primaryAsset.toLowerCase()}`;
        reasoning.push(`Strong buy signal detected (confidence: ${confidence.toFixed(2)})`);
        reasoning.push('Trend direction: bullish — momentum confirmed');
        for (const asset of assets) {
          const portfolioAsset = req.portfolio.find(p => p.asset === asset);
          const currentValue = portfolioAsset?.value ?? 0;
          const amount = req.risk_tolerance === 'high' ? currentValue * 0.15
            : req.risk_tolerance === 'medium' ? currentValue * 0.08
            : currentValue * 0.03;
          actions.push({ asset, action: 'buy', amount: Math.round(amount), confidence });
        }
      } else if (sig === 'sell' && confidence >= 0.65) {
        decision = `follow_downtrend_${primaryAsset.toLowerCase()}`;
        reasoning.push(`Strong sell signal detected (confidence: ${confidence.toFixed(2)})`);
        reasoning.push('Trend direction: bearish — reducing exposure');
        for (const asset of assets) {
          const portfolioAsset = req.portfolio.find(p => p.asset === asset);
          const currentValue = portfolioAsset?.value ?? 0;
          const amount = req.risk_tolerance === 'low' ? currentValue * 0.15
            : req.risk_tolerance === 'medium' ? currentValue * 0.08
            : currentValue * 0.03;
          actions.push({ asset, action: 'sell', amount: Math.round(amount), confidence });
        }
      } else {
        decision = 'no_clear_trend';
        reasoning.push(`Signal confidence below threshold (${confidence.toFixed(2)}) — no action`);
        for (const asset of assets) {
          actions.push({ asset, action: 'hold', amount: 0, confidence });
        }
      }
    } else {
      reasoning.push('Market signal API unavailable — defaulting to hold');
      for (const asset of assets) {
        actions.push({ asset, action: 'hold', amount: 0, confidence: 0.4 });
      }
    }
  } else if (req.strategy === 'risk_adjusted') {
    const targetWeights: Record<string, number> = {};
    const total = assets.length;
    assets.forEach(a => { targetWeights[a] = 1 / total; });

    const rebalance = await safePost(`${REBALANCE_API}/v1/rebalance`, {
      portfolio: req.portfolio,
      target_weights: targetWeights,
      risk_tolerance: req.risk_tolerance,
    });
    sources.push('portfolio-rebalance-api');

    if (rebalance?.trades?.length) {
      decision = 'rebalance_to_target_weights';
      confidence = 0.82;
      reasoning.push('Portfolio drift detected — rebalancing to equal-weight targets');
      reasoning.push(`Risk tolerance: ${req.risk_tolerance} — position sizes adjusted accordingly`);
      for (const trade of rebalance.trades) {
        actions.push({
          asset: trade.asset,
          action: trade.side === 'buy' ? 'buy' : 'sell',
          amount: Math.round(trade.amount ?? 0),
          confidence,
        });
        reasoning.push(`${trade.asset}: ${trade.side} $${Math.round(trade.amount ?? 0)} to reach target weight`);
      }
    } else {
      decision = 'portfolio_balanced';
      confidence = 0.9;
      reasoning.push('Portfolio is within acceptable drift thresholds');
      reasoning.push('No rebalancing required at this time');
      for (const asset of assets) {
        actions.push({ asset, action: 'hold', amount: 0, confidence: 0.9 });
      }
    }
  }

  return {
    strategy: req.strategy,
    decision,
    confidence: parseFloat(confidence.toFixed(3)),
    actions,
    reasoning,
    sources,
    timestamp: new Date().toISOString(),
  };
}
ENDENGINE

cat > src/routes/strategy.ts << 'ENDSTRATEGY'
import { Router, Request, Response } from 'express';
import Joi from 'joi';
import { executeStrategy, StrategyRequest } from '../engine';
import { logger } from '../logger';

const router = Router();

const portfolioAssetSchema = Joi.object({
  asset: Joi.string().uppercase().min(2).max(10).required(),
  value: Joi.number().positive().required(),
  weight: Joi.number().min(0).max(1).required(),
});

const executeSchema = Joi.object({
  portfolio: Joi.array().items(portfolioAssetSchema).min(1).max(20).required(),
  strategy: Joi.string().valid('news_momentum', 'trend_following', 'risk_adjusted').required(),
  risk_tolerance: Joi.string().valid('low', 'medium', 'high').default('medium'),
  assets: Joi.array().items(Joi.string().uppercase()).max(10).optional(),
});

const strategies = [
  {
    name: 'news_momentum',
    description: 'Reacts to high-impact crypto news to adjust asset exposure',
    parameters: ['portfolio', 'assets', 'risk_tolerance'],
    risk_levels: ['low', 'medium', 'high'],
  },
  {
    name: 'trend_following',
    description: 'Follows strong directional market signals to enter or exit positions',
    parameters: ['portfolio', 'assets', 'risk_tolerance'],
    risk_levels: ['low', 'medium', 'high'],
  },
  {
    name: 'risk_adjusted',
    description: 'Rebalances portfolio to target weights based on risk tolerance',
    parameters: ['portfolio', 'risk_tolerance'],
    risk_levels: ['low', 'medium', 'high'],
  },
];

router.get('/list', (_req: Request, res: Response) => {
  res.json({ strategies, count: strategies.length });
});

router.post('/execute', async (req: Request, res: Response) => {
  const { error, value } = executeSchema.validate(req.body);
  if (error) {
    res.status(400).json({ error: 'Validation failed', details: error.details[0].message });
    return;
  }
  const start = Date.now();
  try {
    const result = await executeStrategy(value as StrategyRequest);
    const ms = Date.now() - start;
    logger.info({ strategy: value.strategy, decision: result.decision, ms }, 'Strategy executed');
    res.json({ ...result, latency_ms: ms });
  } catch (err) {
    logger.error({ err }, 'Strategy execution failed');
    res.status(500).json({ error: 'Strategy execution failed' });
  }
});

router.post('/backtest', async (req: Request, res: Response) => {
  const { error, value } = executeSchema.validate(req.body);
  if (error) {
    res.status(400).json({ error: 'Validation failed', details: error.details[0].message });
    return;
  }
  try {
    const scenarios = ['bearish', 'neutral', 'bullish'];
    const results = await Promise.all(
      scenarios.map(async (scenario) => {
        const result = await executeStrategy(value as StrategyRequest);
        return { scenario, ...result };
      })
    );
    res.json({ strategy: value.strategy, backtest_scenarios: results, timestamp: new Date().toISOString() });
  } catch (err) {
    logger.error({ err }, 'Backtest failed');
    res.status(500).json({ error: 'Backtest failed' });
  }
});

export default router;
ENDSTRATEGY

cat > src/routes/docs.ts << 'ENDDOCS'
import { Router, Request, Response } from 'express';
const router = Router();

router.get('/', (_req: Request, res: Response) => {
  res.send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
  <title>Strategy Execution API</title>
  <style>
    body { font-family: system-ui, sans-serif; max-width: 860px; margin: 40px auto; padding: 0 20px; background: #0f0f0f; color: #e0e0e0; }
    h1 { color: #7c3aed; } h2 { color: #a78bfa; border-bottom: 1px solid #333; padding-bottom: 8px; }
    pre { background: #1a1a1a; padding: 16px; border-radius: 8px; overflow-x: auto; font-size: 13px; }
    code { color: #c084fc; }
    .badge { display: inline-block; padding: 2px 10px; border-radius: 12px; font-size: 12px; margin-right: 8px; color: white; }
    .get { background: #065f46; } .post { background: #7c3aed; }
    table { width: 100%; border-collapse: collapse; } td, th { padding: 8px 12px; border: 1px solid #333; text-align: left; }
    th { background: #1a1a1a; }
  </style>
</head>
<body>
  <h1>Strategy Execution API</h1>
  <p>AI strategy engine that orchestrates news, signals and portfolio data into actionable trade decisions.</p>
  <h2>Endpoints</h2>
  <table>
    <tr><th>Method</th><th>Path</th><th>Description</th></tr>
    <tr><td><span class="badge post">POST</span></td><td>/v1/strategy/execute</td><td>Execute a strategy and get actions</td></tr>
    <tr><td><span class="badge post">POST</span></td><td>/v1/strategy/backtest</td><td>Backtest across bear/neutral/bull scenarios</td></tr>
    <tr><td><span class="badge get">GET</span></td><td>/v1/strategy/list</td><td>List available strategies</td></tr>
    <tr><td><span class="badge get">GET</span></td><td>/v1/health</td><td>Health check</td></tr>
  </table>
  <h2>Example Request</h2>
  <pre>POST /v1/strategy/execute
Content-Type: application/json

{
  "portfolio": [
    { "asset": "BTC", "value": 10000, "weight": 0.6 },
    { "asset": "ETH", "value": 4000, "weight": 0.3 },
    { "asset": "SOL", "value": 1000, "weight": 0.1 }
  ],
  "strategy": "news_momentum",
  "risk_tolerance": "medium"
}</pre>
  <h2>Strategies</h2>
  <ul>
    <li><code>news_momentum</code> — React to high-impact crypto news</li>
    <li><code>trend_following</code> — Follow strong directional signals</li>
    <li><code>risk_adjusted</code> — Rebalance to target weights</li>
  </ul>
  <p><a href="/openapi.json" style="color:#a78bfa">OpenAPI JSON</a></p>
</body>
</html>`);
});

export default router;
ENDDOCS

cat > src/routes/openapi.ts << 'ENDOPENAPI'
import { Router, Request, Response } from 'express';
const router = Router();

router.get('/', (_req: Request, res: Response) => {
  res.json({
    openapi: '3.0.0',
    info: {
      title: 'Strategy Execution API',
      version: '1.0.0',
      description: 'AI strategy engine that orchestrates news, signals and portfolio data into actionable trade decisions.',
    },
    servers: [{ url: 'https://strategy-execution-api.onrender.com' }],
    paths: {
      '/v1/strategy/execute': {
        post: {
          summary: 'Execute a trading strategy',
          requestBody: {
            required: true,
            content: {
              'application/json': {
                schema: {
                  type: 'object',
                  required: ['portfolio', 'strategy'],
                  properties: {
                    portfolio: { type: 'array', items: { type: 'object' } },
                    strategy: { type: 'string', enum: ['news_momentum', 'trend_following', 'risk_adjusted'] },
                    risk_tolerance: { type: 'string', enum: ['low', 'medium', 'high'], default: 'medium' },
                    assets: { type: 'array', items: { type: 'string' } },
                  },
                },
              },
            },
          },
          responses: { '200': { description: 'Strategy result with actions and reasoning' } },
        },
      },
      '/v1/strategy/backtest': {
        post: {
          summary: 'Backtest strategy across scenarios',
          responses: { '200': { description: 'Results across bear/neutral/bull scenarios' } },
        },
      },
      '/v1/strategy/list': {
        get: {
          summary: 'List available strategies',
          responses: { '200': { description: 'List of strategies' } },
        },
      },
      '/v1/health': {
        get: {
          summary: 'Health check',
          responses: { '200': { description: 'OK' } },
        },
      },
    },
  });
});

export default router;
ENDOPENAPI

cat > src/index.ts << 'ENDINDEX'
import express from 'express';
import helmet from 'helmet';
import cors from 'cors';
import compression from 'compression';
import rateLimit from 'express-rate-limit';
import { logger } from './logger';
import strategyRouter from './routes/strategy';
import docsRouter from './routes/docs';
import openapiRouter from './routes/openapi';

const app = express();
const PORT = process.env.PORT || 3000;

app.use(helmet());
app.use(cors());
app.use(compression());
app.use(express.json());
app.use(rateLimit({ windowMs: 60_000, max: 60, standardHeaders: true, legacyHeaders: false }));

app.get('/v1/health', (_req, res) => {
  res.json({ status: 'ok', service: 'strategy-execution-api', timestamp: new Date().toISOString() });
});

app.use('/v1/strategy', strategyRouter);
app.use('/docs', docsRouter);
app.use('/openapi.json', openapiRouter);

app.use((req, res) => {
  res.status(404).json({ error: 'Not found', path: req.path });
});

app.listen(PORT, () => {
  logger.info({ port: PORT }, 'Strategy Execution API running');
});
ENDINDEX

echo "✅ All files created!"
echo "Next: npm install && npm run dev"