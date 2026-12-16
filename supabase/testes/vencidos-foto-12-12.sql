-- Acrescenta na foto de sábado 12/12/2026 (semana de 14/12) os títulos que estavam VENCIDOS E EM ABERTO
-- naquele momento, com vencimento de até 30 dias antes da segunda 14/12 (14/11 a 13/12).
-- É o que a regra nova (migration 20261216000000_foto_vencidos.sql) faz sozinha a partir da foto de 19/12.
-- Rode DEPOIS da migration. Pode rodar de novo sem duplicar.
--
-- "Em aberto na hora da foto" = ainda em aberto hoje, ou pago depois do sábado 12/12.

insert into public.foto_itens (foto_id, titulo_id, filial_id, historico_id, fornecedor_id, fornecedor_nome,
                               numero_titulo, data_vencimento, valor_nominal, valor_pago, valor_pendente, atrasado)
select f.id, t.id, t.filial_id, t.historico_id, t.fornecedor_id, t.fornecedor_nome,
       t.numero_titulo, t.data_vencimento, t.valor_nominal,
       0,
       t.valor_pendente + case when t.data_ultimo_pagamento > '2026-12-12' then t.valor_pago else 0 end,
       true
  from public.titulos_pagar t, public.fotos f
 where f.semana_inicio = '2026-12-14'
   and t.data_cancelamento is null
   and t.valor_nominal > 0
   and t.data_vencimento between '2026-11-14' and '2026-12-13'
   and (t.valor_pendente > 0 or t.data_ultimo_pagamento > '2026-12-12')
on conflict do nothing;

update public.fotos f
   set qtd = s.qtd, total = s.total
  from (select foto_id, count(*) as qtd, sum(valor_nominal) as total from public.foto_itens group by foto_id) s
 where s.foto_id = f.id and f.semana_inicio = '2026-12-14';

select count(*) as vencidos_na_foto, sum(valor_pendente) as valor
  from public.foto_itens i join public.fotos f on f.id = i.foto_id
 where f.semana_inicio = '2026-12-14' and i.atrasado;
