-- Ajustes da previsão (08/12/2026), depois da conferência com o Relatório Contas a Pagar de 05/12:
--
--  1) NOVA ROTINA DO FINANCEIRO: a semana é de SEGUNDA a DOMINGO, pelo vencimento.
--     Na segunda paga-se tudo o que vence até o domingo seguinte, então sábado e domingo
--     não são mais empurrados para a semana seguinte: data_prevista passa a ser o próprio vencimento.
--  2) O valor previsto é o PENDENTE na foto (o que vai ser pago de fato). Título com abatimento
--     (ex.: nominal 8.481,68, pendente 6.781,68) entra por 6.781,68. Pagamento parcial feito antes
--     da foto não conta como "pago na semana".
--  3) numero_titulo volta como texto: números com 17 dígitos perdiam os últimos algarismos.
--
-- Pode ser rodada de novo sem problema.

create or replace function public.data_prevista(d date)
returns date
language sql
immutable
as $$
  select d   -- semana de segunda a domingo: o vencimento é a própria data prevista
$$;

drop function if exists public.previsao_titulos(date, date);

create or replace function public.previsao_titulos(p_de date, p_ate date)
returns table (
  semana date, data_ref date, situacao text, projecao boolean, foto_semana date,
  titulo_id integer, numero_titulo text, filial_id integer, historico_id integer, historico_erp text,
  grupo text, categoria text, subcategoria text, fornecedor_nome text,
  venc_foto date, venc_atual date, valor_foto numeric, valor_atual numeric,
  valor_pago numeric, valor_pendente numeric, data_pagamento date
)
language sql
stable
security invoker
set search_path = public
as $$
  with semanas as (
    select gs::date as semana
    from generate_series(date_trunc('week', p_de), date_trunc('week', p_ate), interval '7 days') gs
  ),
  sf as (
    select s.semana, f.id as foto_id, f.semana_inicio as foto_semana
    from semanas s
    left join lateral (
      select id, semana_inicio from fotos where semana_inicio <= s.semana order by semana_inicio desc limit 1
    ) f on true
  ),
  prev as (
    select sf.semana, sf.foto_semana, i.titulo_id, i.filial_id, i.historico_id, i.fornecedor_nome,
           i.numero_titulo, i.data_vencimento, i.valor_nominal, i.valor_pago, i.valor_pendente,
           data_prevista(i.data_vencimento) as dp_foto
    from sf
    join foto_itens i on i.foto_id = sf.foto_id
    where date_trunc('week', data_prevista(i.data_vencimento))::date = sf.semana
  ),
  atual as (
    select t.*,
           data_prevista(t.data_vencimento)                      as dp,
           (t.valor_pago > 0 and t.valor_pendente <= 0)           as quitado,
           (t.data_cancelamento is not null or t.valor_nominal <= 0) as fora
    from titulos_pagar t
  ),
  linhas as (
    select p.semana, p.dp_foto as data_ref,
           case
             when a.id is null or a.fora                               then 'cancelado'
             when date_trunc('week', a.dp)::date <> p.semana           then 'adiado'
             when p.valor_pendente <= 0 and p.valor_pago > 0           then 'pago_antes'
             when a.quitado                                            then 'pago'
             else 'a_pagar'
           end as situacao,
           p.foto_semana < p.semana as projecao, p.foto_semana,
           p.titulo_id, coalesce(a.numero_titulo, p.numero_titulo)::text as numero_titulo,
           coalesce(a.filial_id, p.filial_id) as filial_id, coalesce(a.historico_id, p.historico_id) as historico_id,
           coalesce(a.fornecedor_nome, p.fornecedor_nome) as fornecedor_nome,
           p.data_vencimento as venc_foto, a.data_vencimento as venc_atual,
           -- na foto: o pendente (o que ia ser pago); se já estava quitado, o valor pago
           case when p.valor_pendente <= 0 and p.valor_pago > 0 then p.valor_pago else p.valor_pendente end as valor_foto,
           -- hoje: descontado o que já estava pago quando a foto saiu (pagamento parcial antigo)
           (case when a.quitado or a.fora then a.valor_pago else a.valor_pago + a.valor_pendente end)
             - case when p.valor_pendente > 0 then p.valor_pago else 0 end as valor_atual,
           a.valor_pago - case when p.valor_pendente > 0 then p.valor_pago else 0 end as valor_pago,
           a.valor_pendente, a.data_ultimo_pagamento as data_pagamento
    from prev p
    left join atual a on a.id = p.titulo_id
    union all
    select sf.semana, a.dp,
           case
             when sf.foto_id is null then 'sem_foto'
             when exists (select 1 from foto_itens i where i.foto_id = sf.foto_id and i.titulo_id = a.id) then 'veio_adiado'
             else 'imprevisto'
           end,
           sf.foto_semana < sf.semana, sf.foto_semana,
           a.id, a.numero_titulo::text, a.filial_id, a.historico_id, a.fornecedor_nome,
           null::date, a.data_vencimento, null::numeric,
           case when a.quitado then a.valor_pago else a.valor_pago + a.valor_pendente end,
           a.valor_pago, a.valor_pendente, a.data_ultimo_pagamento
    from atual a
    join sf on sf.semana = date_trunc('week', a.dp)::date
    where not a.fora
      and not exists (select 1 from prev p where p.titulo_id = a.id and p.semana = sf.semana)
  )
  select l.semana, l.data_ref, l.situacao, coalesce(l.projecao, false), l.foto_semana,
         l.titulo_id, l.numero_titulo, l.filial_id, l.historico_id,
         coalesce(d.historico_erp, 'Histórico ' || l.historico_id),
         case when d.situacao = 'classificado' then d.grupo end,
         case when d.situacao = 'classificado' then d.categoria end,
         case when d.situacao = 'classificado' then d.subcategoria end,
         l.fornecedor_nome, l.venc_foto, l.venc_atual, l.valor_foto, l.valor_atual,
         l.valor_pago, l.valor_pendente, l.data_pagamento
  from linhas l
  left join de_para_historicos d on d.historico_id = l.historico_id
  where l.data_ref between p_de and p_ate
    and coalesce(d.situacao, '') <> 'fora'
  order by l.data_ref, l.titulo_id
$$;

grant execute on function public.previsao_titulos(date, date) to authenticated, service_role;
