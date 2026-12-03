-- Run against the isolated benchmark database after all its rounds settle.
WITH claim_posts AS (
  SELECT settlement_id,
    SUM(IF(kind='receive',delta,0)) AS receive_amount,
    SUM(IF(kind='payout',delta,0)) AS paid,
    SUM(IF(kind='payout_income',delta,0)) AS sender_income,
    SUM(IF(kind='fee',delta,0)) AS fee_amount,
    SUM(IF(kind='owner_share',delta,0)) AS owner_income
  FROM mine_ledger
  WHERE packet_id IN (SELECT id FROM mine_packets WHERE group_id LIKE 'perf-%')
  GROUP BY settlement_id
)
SELECT COUNT(*) AS checked_claims,
  SUM(l.settlement_id IS NULL OR c.amount<>l.receive_amount OR c.payout<>-l.paid
    OR c.payout-c.fee-c.share<>l.sender_income OR c.fee<>l.fee_amount OR c.share<>l.owner_income
    OR c.hit<>JSON_CONTAINS(p.mines,CAST(MOD(c.amount*100,10) AS JSON))
    OR c.payout<>IF(c.hit,p.payout,0)
    OR c.fee<>TRUNCATE(c.payout*p.fee_rate*0.0001,2)
    OR c.share<>TRUNCATE(c.payout*p.share_rate*0.0001,2)) AS mismatch
FROM mine_claims c
JOIN mine_packets p ON p.id=c.packet_id
LEFT JOIN claim_posts l ON l.settlement_id=CONCAT('claim:',c.id)
WHERE p.group_id LIKE 'perf-%';

SELECT COUNT(*) AS checked_packets,
  SUM(p.original<>p.distributed+p.deduction OR p.remaining<>0
    OR p.claimed<>COALESCE(c.n,0) OR p.distributed<>COALESCE(c.amount,0)+p.refunded) AS mismatch
FROM mine_packets p
LEFT JOIN (SELECT packet_id,SUM(amount) amount,COUNT(*) n FROM mine_claims GROUP BY packet_id) c ON c.packet_id=p.id
WHERE p.group_id LIKE 'perf-%';
