function proj = setupProject()
%SETUPPROJECT  Create (or reopen) the RECAP MATLAB project.
%
%   proj = setupProject()
%
%   Run this ONCE from this folder. It creates RECAP.prj with
%   matlab.project.createProject, adds the source folders to the project
%   path, registers every file that exists, labels them, and wires up the
%   startup and shutdown scripts. Running it again on an existing project
%   just reopens it and re-registers anything new that has appeared since
%   (so it is safe to re-run after each phase adds its files).
%
%   The .prj is generated rather than hand-written on purpose: the project
%   file is an XML bundle that MATLAB manages itself, and editing it by
%   hand breaks the project.
%
%   RECAP micro-grid, normal model and baseline data.

root = fileparts(mfilename('fullpath'));
name = 'RECAP';

%% ---- Make sure the folder tree exists -------------------------------
folders = { ...
    'models', ...
    'data', 'data/raw', 'data/normal', ...
    'scripts', ...
    'docs', ...
    'work'};
for k = 1:numel(folders)
    f = fullfile(root, folders{k});
    if ~isfolder(f)
        mkdir(f);
    end
end

%% ---- Create or open the project -------------------------------------
prjFile = fullfile(root, [name '.prj']);
if isfile(prjFile) || isfolder(fullfile(root, 'resources'))
    fprintf('Project already exists, reopening it.\n');
    proj = openProject(root);
else
    proj = matlab.project.createProject('Folder', root, 'Name', name);
    fprintf('Created %s\n', prjFile);
end

%% ---- Project path ---------------------------------------------------
% Folders that must be on the path: the code folders, plus data/raw so the
% model's PreLoadFcn finds SmallScaleMicroGridSolarLoadData24h.mat by name.
pathFolders = {'scripts', 'models', 'data/raw'};
for k = 1:numel(pathFolders)
    f = fullfile(root, pathFolders{k});
    if isfolder(f)
        addIfMissingPath(proj, f);
    end
end

%% ---- Register the files ---------------------------------------------
% Everything that exists right now. Folders that later phases will fill
% are registered again the next time you run this script.
addTree(proj, fullfile(root, 'models'),  {'.slx', '.mdl', '.mat'});
addTree(proj, fullfile(root, 'scripts'), {'.m', '.mlx'});
addTree(proj, fullfile(root, 'data'),    {'.csv', '.mat'});
addTree(proj, fullfile(root, 'docs'),    {'.md', '.txt'});
addFileIfPresent(proj, fullfile(root, 'README.md'));
addFileIfPresent(proj, fullfile(root, 'PROJECT_STATUS.md'));

%% ---- Startup and shutdown -------------------------------------------
startupFile = fullfile(root, 'scripts', 'startupProject.m');
if isfile(startupFile)
    try
        addStartupFile(proj, startupFile);
    catch
        % already registered
    end
end
shutdownFile = fullfile(root, 'scripts', 'shutdownProject.m');
if isfile(shutdownFile)
    try
        addShutdownFile(proj, shutdownFile);
    catch
    end
end

%% ---- Labels ---------------------------------------------------------
% Uses the built-in Classification category so the project browser groups
% the files sensibly. Wrapped in try/catch: labelling is cosmetic and
% must never stop the project being created.
labelTree(proj, fullfile(root, 'models'),  'Design');
labelTree(proj, fullfile(root, 'scripts'), 'Design');
labelTree(proj, fullfile(root, 'docs'),    'Artifact');
labelTree(proj, fullfile(root, 'data'),    'Derived');

%% ---- Keep generated output out of the project -----------------------
try
    proj.SimulinkCacheFolder    = fullfile(root, 'work', 'cache');
    proj.SimulinkCodeGenFolder  = fullfile(root, 'work', 'codegen');
catch
    % Older releases name these differently; harmless if it fails.
end

fprintf('\n%s is set up. Open it in future with:  openProject(''%s'')\n', name, root);
fprintf('Run  projectStatus  to see which phase files are still missing.\n');

end

% =====================================================================
function addIfMissingPath(proj, folder)
try
    addPath(proj, folder);
catch ME
    if ~contains(ME.message, 'already')
        rethrow(ME);
    end
end
end

function addFileIfPresent(proj, file)
if isfile(file)
    try
        addFile(proj, file);
    catch
        % already in the project
    end
end
end

function addTree(proj, folder, exts)
if ~isfolder(folder)
    return
end
for k = 1:numel(exts)
    f = dir(fullfile(folder, '**', ['*' exts{k}]));
    for j = 1:numel(f)
        if ~f(j).isdir
            addFileIfPresent(proj, fullfile(f(j).folder, f(j).name));
        end
    end
end
end

function labelTree(proj, folder, labelName)
if ~isfolder(folder)
    return
end
f = dir(fullfile(folder, '**', '*'));
for j = 1:numel(f)
    if f(j).isdir
        continue
    end
    try
        pf = findFile(proj, fullfile(f(j).folder, f(j).name));
        addLabel(pf, 'Classification', labelName);
    catch
        % file not in project, or already labelled
    end
end
end
