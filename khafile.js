let project = new Project('Slug');

project.addSources('Sources');
project.addShaders('Shaders');
project.addDefine('kha_slug');

resolve(project);
