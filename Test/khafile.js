let project = new Project('SlugTest');

project.addSources('Sources');
project.addAssets('Assets/**');
await project.addProject('..');

resolve(project);
