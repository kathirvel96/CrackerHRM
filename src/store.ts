import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import {demo, type TableName, type RecordRow} from './data';
const url=import.meta.env.VITE_SUPABASE_URL;
const key=import.meta.env.VITE_SUPABASE_ANON_KEY;
export const isLive=!!(url&&key&&!url.includes('YOUR-PROJECT'));
export const supabase:SupabaseClient|null=isLive?createClient(url,key):null;
const STORAGE='shiftwise-demo-v1';
export const cloneDemo=()=>JSON.parse(JSON.stringify(demo)) as Record<TableName,RecordRow[]>;
export const getDemo=()=>{try{const v=localStorage.getItem(STORAGE);if(v)return {...cloneDemo(),...JSON.parse(v)};}catch{}return cloneDemo();};
export const saveDemo=(state:Record<string,any>)=>localStorage.setItem(STORAGE,JSON.stringify(state));
export const dbTables:TableName[]=['departments','shifts','employees','attendance','leaves','overtime','announcements','payroll','holidays','settings'];
export async function loadLive(){if(!supabase)throw Error('Supabase not configured');const results=await Promise.all(dbTables.map(async t=>{const {data,error}=await supabase.from(t).select('*').limit(5000);if(error)throw new Error(`${t}: ${error.message}`);return [t,data||[]] as const}));return Object.fromEntries(results) as Record<TableName,RecordRow[]>}
export async function saveLive(table:TableName,row:RecordRow){if(!supabase)throw Error('Not connected');const {data,error}=await supabase.from(table).upsert(row).select().single();if(error)throw error;return data;}
export async function removeLive(table:TableName,id:string){if(!supabase)throw Error('Not connected');const {error}=await supabase.from(table).delete().eq('id',id);if(error)throw error;}
export async function rpc(name:string,args:RecordRow){if(!supabase)throw Error('Not connected');const {data,error}=await supabase.rpc(name,args);if(error)throw error;return data;}
