import { describe, expect, it } from '@ohos/hypium'
import { FirstModelOutput } from '../../../main/ets/utils/clientTtft'
import { calculatePerfMetrics, formatPerfMetrics, formatGenerationStatus } from '../../../main/ets/utils/generationText'

export default function generationMetricsTest(): void {
  describe('GenerationMetrics', () => {
    it('usesDecodeOnlyTimeForTpotAndTps', 0, () => {
      const metrics = calculatePerfMetrics(1500, 2500, 6, false, 500)
      expect(metrics.ttft).assertEqual(500)
      expect(metrics.tpot).assertEqual(200)
      expect(metrics.tokensPerSec).assertEqual(5)
      expect(metrics.tokens).assertEqual(6)
    })

    it('avoidsInventedRatesForZeroOrOneToken', 0, () => {
      const metrics = calculatePerfMetrics(1200, 1500, 1)
      expect(metrics.tpot).assertEqual(0)
      expect(metrics.tokensPerSec).assertEqual(0)
    })

    it('labelsEstimatedCountsAndDerivedRatesWithoutChangingMeasuredWait', 0, () => {
      const metrics = calculatePerfMetrics(1500, 2500, 6, true, 500)
      expect(metrics.tokensEstimated).assertTrue()
      expect(formatPerfMetrics(metrics)).assertEqual('TTFT 500 ms，约 5 tok/s，约 6 tokens')
      expect(formatGenerationStatus('正文', true, {
        text: '正文', generatedTokens: 6, generatedTokensEstimated: true, stopReason: 'eos'
      })).assertContain('约 6 tokens')
    })

    it('formatsMeasuredClientTtftAndSkipsUnmarkedValues', 0, () => {
      expect(formatPerfMetrics(calculatePerfMetrics(1500, 2500, 6, false, 500)))
        .assertEqual('TTFT 500 ms，5 tok/s，6 tokens')
      expect(formatPerfMetrics({ ttft: 500, tpot: 200, tokensPerSec: 5, tokens: 6 }))
        .assertEqual('5 tok/s，6 tokens')
    })

    it('recordsOnlyModelContentAndKeepsTheFirstArrival', 0, () => {
      const first = new FirstModelOutput()
      first.observe('  <thi', true, 100)
      first.observe('nk>\n</think><|im_end|>助', true, 110)
      first.observe('手：  ', true, 120)
      expect(first.elapsed(90) === undefined).assertTrue()
      first.observe('你好', true, 130)
      first.observe('世界', true, 140)
      expect(first.elapsed(90)).assertEqual(40)
    })
  })
}
