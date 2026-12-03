import { useState } from 'react';
import { render, screen, fireEvent } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { expect, it, vi } from 'vitest';
import { initialValues, ParameterForm, saveDefaults } from '../shared/ParameterForm';
import type { ParameterDefinition, ParameterKind } from '../api/types';
import { pickPath } from '../api/desktop';
vi.mock('../api/desktop', () => ({pickPath: vi.fn(async (dir: boolean) => dir ? '/project' : '/file.txt')}));

const kinds: ParameterKind[] = ['text','multiline','integer','number','boolean','choice','radio','file','directory','android_device','secret'];
const fields: ParameterDefinition[] = kinds.map(kind => ({id: kind, label: kind, kind, default: '', required: false, placeholder: '',
  options: ['A', {label: 'Second', value: 'B'}]}));
it('edits all eleven parameter kinds and dispatches the correct path picker', async () => {
  const user = userEvent.setup();
  function Example() {
    const [values, change] = useState(initialValues(fields));
    return <><ParameterForm fields={fields} values={values} onChange={change}
      devices={[{serial:'serial-1', model:'Pixel', device:null, product:null, state:'device', transport_id:null}]}/>
      <output>{JSON.stringify(values)}</output></>;
  }
  render(<Example/>);
  for (const [name,value] of [['text','hello'],['multiline','one\ntwo'],['integer','7'],['number','1.25'],['secret','private']]) {
    fireEvent.change(screen.getByLabelText(name), {target:{value}});
  }
  await user.click(screen.getByLabelText('boolean'));
  await user.selectOptions(screen.getByLabelText('choice'), 'B');
  await user.click(screen.getByRole('radio', {name:'Second'}));
  await user.selectOptions(screen.getByLabelText('android_device'), 'serial-1');
  await user.click(screen.getByRole('button', {name:'Browse for file'}));
  await user.click(screen.getByRole('button', {name:'Browse for directory'}));
  expect(pickPath).toHaveBeenCalledWith(true);
  expect(pickPath).toHaveBeenCalledWith(false);
  expect(screen.getByLabelText('secret')).toHaveAttribute('type','password');
  expect(JSON.parse(screen.getByRole('status').textContent!)).toEqual({text:'hello',multiline:'one\ntwo',integer:'7',number:'1.25',boolean:true,
    choice:'B',radio:'B',file:'/file.txt',directory:'/project',android_device:'serial-1',secret:'private'});
});
it('persists non-secret defaults per tool, including false and empty strings', () => {
  saveDefaults('example', fields, {text:'saved', boolean:false, secret:'private'});
  expect(initialValues(fields, 'example')).toMatchObject({text:'saved',boolean:false,secret:''});
  expect(localStorage.getItem('pt.defaults.example')).not.toContain('private');
  expect(initialValues(fields, 'another').text).toBe('');
});
