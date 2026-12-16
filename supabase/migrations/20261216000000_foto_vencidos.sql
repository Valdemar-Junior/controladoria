-- Foto de sábado passa a levar também os VENCIDOS EM ABERTO de até 30 dias antes da segunda
-- (ex.: estacionamento do Partage que ficou para trás). Eles são pagos na segunda da semana da foto:
--  * na previsão entram na semana da foto, na segunda-feira (data_ref), com o vencimento real em venc_foto;
--  * na semana em que venceram e não foram pagos, passam a aparecer como "adiado" (rolaram para a
--    semana seguinte), para não contar duas vezes.
-- Vale a partir da próxima foto. Pode ser rodada de novo sem problema.

alter table public.foto_itens add column if not exists atrasado boolean not null default false;

create or replace function public.tirar_foto(p_semana date default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  -- +2 dias: sábado/domingo caem na semana da segunda seguinte; dia útil fica na própria semana
  v_semana date := date_trunc('week', coalesce(p_semana, (now() at time zone 'America/Fortaleza')::date) + 2)::date;
  v_ate    date := (date_trunc('month', v_semana) + interval '2 months' - interval '1 day')::date;
  v_foto   bigint;
  v_qtd    int;
  v_total  numeric;
begin
  delete from fotos where semana_inicio = v_semana;
  insert into fotos (semana_inicio, ate) values (v_semana, v_ate) returning id into v_foto;

  insert into foto_itens (foto_id, titulo_id, filial_id, historico_id, fornecedor_id, fornecedor_nome,
                          numero_titulo, data_vencimento, valor_nominal, valor_pago, valor_pendente, atrasado)
  select v_foto, t.id, t.filial_id, t.historico_id, t.fornecedor_id, t.fornecedor_nome,
         t.numero_titulo, t.data_vencimento, t.valor_nominal, t.valor_pago, t.valor_pendente,
         t.data_vencimento < v_semana
  from titulos_pagar t
  where t.data_cancelamento is null
    and t.valor_nominal > 0
    and (
      -- vence na semana e nas seguintes (aberto ou pago)
      data_prevista(t.data_vencimento) between v_semana and v_ate
      -- vencido nos últimos 30 dias e ainda em aberto: vai ser pago nesta segunda
      or (t.data_vencimento >= v_semana - 30 and t.data_vencimento < v_semana and t.valor_pendente > 0)
    );

  select count(*), coalesce(sum(valor_nominal), 0) into v_qtd, v_total from foto_itens where foto_id = v_foto;
  update fotos set qtd = v_qtd, total = v_total where id = v_foto;

  return jsonb_build_object('foto', v_foto, 'semana', v_semana, 'ate', v_ate, 'titulos', v_qtd, 'total', v_total,
                            'vencidos', (select count(*) from foto_itens where foto_id = v_foto and atrasado));
end
$$;

revoke all on function public.tirar_foto(date) from public, anon, authenticated;
grant execute on function public.tirar_foto(date) to service_role;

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
           i.numero_titulo, i.data_vencimento, i.valor_nominal, i.valor_pago, i.valor_pendente, i.atrasado,
           -- vencido em aberto: é pago na segunda da semana da foto
           case when i.atrasado then sf.semana else data_prevista(i.data_vencimento) end as dp_foto
    from sf
    join foto_itens i on i.foto_id = sf.foto_id
    where (not i.atrasado and date_trunc('week', data_prevista(i.data_vencimento))::date = sf.semana)
       or (i.atrasado and sf.foto_semana = sf.semana)   -- vencidos só na semana da própria foto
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
             -- vencimento remarcado para outra semana
             when not p.atrasado and date_trunc('week', a.dp)::date <> p.semana then 'adiado'
             when p.atrasado and a.data_vencimento <> p.data_vencimento
                  and date_trunc('week', a.dp)::date <> p.semana       then 'adiado'
             -- não foi pago e rolou para uma foto seguinte como vencido
             when exists (
                    select 1 from foto_itens i2 join fotos f2 on f2.id = i2.foto_id
                    where i2.titulo_id = p.titulo_id and i2.atrasado and f2.semana_inicio > p.semana
                  )                                                     then 'adiado'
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
      and not exists (
        select 1 from foto_itens i2 join fotos f2 on f2.id = i2.foto_id
        where i2.titulo_id = a.id and i2.atrasado and f2.semana_inicio > sf.semana
      )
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
