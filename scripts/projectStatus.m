function projectStatus(mode)
%PROJECTSTATUS  Which phase outputs exist and which are still missing.
%
%   projectStatus          % full checklist
%   projectStatus('short') % one line, used by the startup script

arguments
    mode (1,:) char {mustBeMember(mode, {'full','short'})} = 'full'
end

proj = currentProject;
root = proj.RootFolder;
S = microgrid_signals();

items = {
    'Included',  'models/EC.slx'
    'Included',  'data/raw/SmallScaleMicroGridSolarLoadData24h.mat'
    'Included',  'README.md'
    'Included',  'scripts/build_normal_model.m'
    'Included',  'scripts/makeCommunity.m'
    'Included',  'scripts/exportNormalData.m'
    'Included',  'scripts/checkNormalData.m'
    'Phase 1', 'models/normal_model.slx'
    'Phase 2', 'data/normal/normal_H3_PV.csv'
    'Phase 2', 'data/normal/normal_H2_PV.csv'
    'Phase 2', 'data/normal/normal_H3_load.csv'
    'Phase 2', 'data/normal/normal_H2_load.csv'
    'Phase 2', 'data/normal/normal_inverter.csv'
    'Phase 2', 'data/normal/normal_grid.csv'
    };

present = cellfun(@(f) isfile(fullfile(root, f)), items(:,2));

if strcmp(mode, 'short')
    fprintf('%d of %d phase files present.\n', sum(present), numel(present));
    return
end

fprintf('\nRECAP -- what exists\n');
fprintf('---------------------------\n');
lastPhase = '';
for k = 1:size(items,1)
    if ~strcmp(items{k,1}, lastPhase)
        fprintf('\n%s\n', items{k,1});
        lastPhase = items{k,1};
    end
    if present(k)
        mark = 'x';
    else
        mark = ' ';
    end
    fprintf('  [%s] %s\n', mark, items{k,2});
end
fprintf('\n%d of %d present.\n', sum(present), numel(present));

% The street the model is built for: the pop-up's answer if there is one.
cfg = fullfile(root, 'scripts', 'community_types.mat');
if isfile(cfg)
    c = load(cfg);
    fprintf(['\nCommunity (your answer to makeCommunity): %d grid only, %d panel and\n' ...
             'battery, %d panel only, %d battery only -- %d homes in four houses.\n\n'], ...
             c.n(1), c.n(2), c.n(3), c.n(4), sum(c.n));
else
    fprintf(['\nCommunity: the 50 homes in scripts/microgrid_params.m (10 grid\n' ...
             'only, 20 panel and battery, 15 panel only, 5 battery only). Run\n' ...
             'makeCommunity to answer the pop-up and build your own.\n\n']);
end
end
