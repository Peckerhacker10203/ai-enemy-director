-- Shared by the settings stage and the runtime map rules.
return {
  {key='start_credits', name='fed-wave-start', default=12, min=0, max=2000},
  {key='credit_cap', name='fed-wave-bank', default=180, min=12, max=2000},
  {key='income', name='fed-wave-income', default=2, min=0, max=100},
  {key='pollution_income', name='fed-wave-pollution', default=12, min=0, max=100},
  {key='loss_income', name='fed-wave-loss', default=8, min=0, max=100},
  {key='active_limit', name='fed-wave-active', default=180, min=1, max=720},
  {key='recruit_max', name='fed-wave-size', default=60, min=1, max=180},
  {key='max_fronts', name='fed-wave-fronts', default=3, min=1, max=6}
}
